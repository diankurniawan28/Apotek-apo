import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../data/repositories/sync_repository.dart';
import '../../domain/enums/sync_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/sync_models.dart';
import '../../domain/utils/rupiah.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';
import '../widgets/akses_laporan_prompt.dart';
import '../../data/repositories/pengguna_repository.dart';

class SyncReconciliationScreen extends StatefulWidget {
  const SyncReconciliationScreen({
    super.key,
    required this.syncRepository,
    this.onReconciled,
  });

  final SyncRepository syncRepository;
  final VoidCallback? onReconciled;

  @override
  State<SyncReconciliationScreen> createState() =>
      _SyncReconciliationScreenState();
}

class _SyncReconciliationScreenState extends State<SyncReconciliationScreen> {
  bool _isLoading = true;
  bool _showCompleted = false;
  int _konflikSetoran = 0;
  String? _errorMessage;
  List<SyncKonflik> _conflicts = const <SyncKonflik>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final list = await widget.syncRepository.listConflicts();
      final konflikSetoran = await widget.syncRepository.countKonflikSetoranKonsinyasi();
      if (!mounted) return;
      setState(() {
        _conflicts = list;
        _konflikSetoran = konflikSetoran;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Gagal memuat daftar konflik: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _bukaSetoran() async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => _RekonsiliasiSetoranScreen(syncRepository: widget.syncRepository),
    ));
    if (mounted) {
      await _load();
      widget.onReconciled?.call();
    }
  }

  Future<void> _catatTahan(SyncKonflik konflik) async {
    final repo = widget.syncRepository;
    final akses = await Navigator.push<AksesLaporan>(context, MaterialPageRoute(
      builder: (ctx) => Scaffold(
        appBar: AppBar(title: const Text('Pemeriksaan APJ')),
        body: AksesLaporanPrompt(namaLaporan: 'Pemeriksaan bukti Tempo',
          repository: repo.pengguna, onVerified: (a) => Navigator.pop(ctx, a)),
      ),
    ));
    if (akses == null || !mounted) return;
    var alasan = '';
    final hasil = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Pertahankan penahanan'),
      content: TextField(maxLines: 4, onChanged: (v) => alasan = v,
        decoration: const InputDecoration(labelText: 'Hasil pemeriksaan dan alasan',
          helperMaxLines: 4, helperText: 'Bandingkan kedua riwayat, bukti kas atau bank dan isi server. '
              'Catat yang belum cocok. Pembayaran tetap terkunci.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
        FilledButton(onPressed: () => Navigator.pop(ctx, alasan), child: const Text('Catat penahanan')),
      ],
    ));
    if (!mounted || hasil == null) return;
    try {
      await repo.catatPenahananTempo(konflik.id, akses, hasil);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Pemeriksaan tercatat. Pembayaran tetap ditahan.')));
      }
    } on DomainValidationException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _openResolveDialog(SyncKonflik konflik) async {
    if (konflik.buktiDitahan) return;
    if (konflik.isKelebihanCicilanTempo) {
      await _load();
      if (!mounted || _errorMessage != null ||
          !_conflicts.any((t) => t.id == konflik.id && t.isTerbuka && !t.buktiDitahan)) {
        return;
      }
    }
    final bool? resolved;
    if (konflik.tipeKonflik == TipeKonflikSync.konflikSaldoAwalNominal) {
      resolved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ReconcileKoreksiSaldoAwalDialog(
          konflik: konflik,
          syncRepository: widget.syncRepository,
        ),
      );
    } else if (konflik.tipeKonflik == TipeKonflikSync.periodeTertutup) {
      resolved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ReconcilePeriodeTertutupDialog(
          konflik: konflik,
          syncRepository: widget.syncRepository,
        ),
      );
    } else if (konflik.tipeKonflik.requiresStockReconciliation &&
        konflik.batchId != null) {
      resolved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ReconcileStockDialog(
          konflik: konflik,
          syncRepository: widget.syncRepository,
        ),
      );
    } else {
      resolved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ReconcileNonStockDialog(
          konflik: konflik,
          syncRepository: widget.syncRepository,
        ),
      );
    }

    if (resolved == true && mounted) {
      await _load();
      widget.onReconciled?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            konflik.tipeKonflik == TipeKonflikSync.konflikSaldoAwalNominal
                ? 'Jurnal koreksi saldo awal dibuat; Neraca ikut berubah.'
                : konflik.tipeKonflik == TipeKonflikSync.periodeTertutup
                    ? 'Jurnal telat diposting ulang ke periode tujuan.'
                    : 'Berita Acara Rekonsiliasi Sync tersimpan.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final openList = _conflicts.where((c) => c.isTerbuka).toList();
    final closedList = _conflicts.where((c) => !c.isTerbuka).toList();
    final criticalOpenCount = openList
        .where((c) => c.tingkat == TingkatKonflikSync.kritisTerkendali)
        .length;
    final visible = _showCompleted ? closedList : openList;

    return Scaffold(
      backgroundColor: AppTheme.canvasBg,
      appBar: AppBar(
        title: const Text('Rekonsiliasi Konflik Sync'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Muat Ulang',
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const Icon(
                          Icons.error_outline,
                          size: 44,
                          color: AppTheme.dangerRed,
                        ),
                        const SizedBox(height: 12),
                        Text(_errorMessage!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Coba Lagi'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    key: const Key('reconcile_scroll'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                    children: <Widget>[
                      if (criticalOpenCount > 0) ...<Widget>[
                        const InfoBannerBox(
                          isWarning: true,
                          icon: Icons.warning_amber_rounded,
                          text:
                              'Terdapat konflik pada obat terkendali (NPP / OOT / Prekursor). Pelaporan bulanan SIPNAP/BPOM tidak boleh difinalisasi sebelum rekonsiliasi oleh Apoteker selesai dan dicatat ke Berita Acara.',
                        ),
                        const SizedBox(height: 12),
                      ],
                      _buildCountsHeader(
                        open: openList.length + _konflikSetoran,
                        critical: criticalOpenCount,
                        history: closedList.length,
                      ),
                      const SizedBox(height: 12),
                      _buildSegment(
                        openCount: openList.length + _konflikSetoran,
                        historyCount: closedList.length,
                      ),
                      const SizedBox(height: 12),
                      if (!_showCompleted && _konflikSetoran > 0) ...<Widget>[
                        Card(
                          child: ListTile(
                            leading: const Icon(
                              Icons.account_balance_outlined,
                              color: AppTheme.brandBlue,
                            ),
                            title: const Text('Periksa Bukti Bank Konsinyasi'),
                            subtitle: Text(
                              '$_konflikSetoran nomor bukti perlu diperiksa APJ.',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: _bukaSetoran,
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (visible.isEmpty && (_showCompleted || _konflikSetoran == 0))
                        _buildEmptyState()
                      else
                        ...visible.map(_buildConflictCard),
                    ],
                  ),
                ),
    );
  }

  /// Ringkasan jumlah konflik dalam satu baris pil: terbuka, kritis, riwayat.
  Widget _buildCountsHeader({
    required int open,
    required int critical,
    required int history,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Status Rekonsiliasi',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.brandBlue,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                StatusPill(
                  text: '$open terbuka',
                  color: open > 0 ? AppTheme.dangerRed : AppTheme.submitTeal,
                  filled: open > 0,
                ),
                if (critical > 0)
                  StatusPill(
                    text: '$critical kritis terkendali',
                    color: AppTheme.criticalDarkRed,
                    filled: true,
                  ),
                StatusPill(text: '$history riwayat', color: AppTheme.textSecondary),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSegment({
    required int openCount,
    required int historyCount,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        ChoiceChip(
          label: Text('Konflik Terbuka ($openCount)'),
          selected: !_showCompleted,
          onSelected: (_) => setState(() => _showCompleted = false),
        ),
        ChoiceChip(
          label: Text('Riwayat ($historyCount)'),
          selected: _showCompleted,
          onSelected: (_) => setState(() => _showCompleted = true),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: <Widget>[
            Icon(
              _showCompleted ? Icons.history : Icons.verified_outlined,
              size: 44,
              color: AppTheme.submitTeal,
            ),
            const SizedBox(height: 10),
            Text(
              _showCompleted
                  ? 'Belum ada riwayat rekonsiliasi.'
                  : 'Tidak ada konflik sync terbuka.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
            ),
            const SizedBox(height: 6),
            Text(
              _showCompleted
                  ? 'Hasil pemeriksaan yang sudah selesai akan tampil di sini.'
                  : 'Gunakan Riwayat untuk melihat pemeriksaan yang sudah selesai.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConflictCard(SyncKonflik konflik) {
    final isOpen = konflik.isTerbuka;
    final isCritical = konflik.tingkat == TingkatKonflikSync.kritisTerkendali;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  StatusPill(
                    text: switch (konflik) {
                      _ when konflik.isKelebihanRefundRetur => 'Kelebihan Pengembalian Retur Tempo',
                      _ when konflik.isBuktiRefundReturTidakKonsisten => 'Periksa Bukti Pengembalian Retur Tempo',
                      _ when konflik.isKelebihanCicilanTempo => 'Kelebihan Cicilan Tempo',
                      _ when konflik.isReturPiutang => 'Selisih Retur Tempo',
                      _ => konflik.tipeKonflik.label,
                    },
                    color: AppTheme.brandBlue,
                  ),
                  StatusPill(
                    text: konflik.tingkat.label,
                    color: isCritical
                        ? AppTheme.criticalDarkRed
                        : const Color(0xFFB45309),
                    filled: isCritical && isOpen,
                  ),
                  StatusPill(
                    text: konflik.isRiwayatSaja &&
                            konflik.status == StatusKonflikSync.terbuka
                        ? 'Diperbarui oleh bukti terbaru'
                        : konflik.menungguBuktiRefund && isOpen
                            ? 'Menunggu bukti pengembalian'
                            : konflik.menungguBuktiRetur && isOpen
                                ? 'Menunggu bukti pembayaran dan retur'
                                : konflik.status.label,
                    color: isOpen ? AppTheme.dangerRed : AppTheme.submitTeal,
                  ),
                  if (konflik.holdsBatch && isOpen)
                    const StatusPill(
                      text: 'Batch Ditahan FEFO',
                      color: AppTheme.dangerRed,
                      filled: true,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (konflik.nomorRekonsiliasi != null) ...<Widget>[
                Text(
                  'BA: ${konflik.nomorRekonsiliasi}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppTheme.brandBlue,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              Text(
                konflik.ringkasanPemeriksaan,
                style: const TextStyle(
                  fontSize: 13.5,
                  color: AppTheme.textPrimary,
                  height: 1.35,
                ),
              ),
              if (konflik.saldoGabungan != null) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  'Saldo gabungan tercatat: ${konflik.saldoGabungan} satuan dasar',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.dangerRed,
                  ),
                ),
              ],
              const SizedBox(height: 6),
              Text(
                'Tiket dibuat pada ${konflik.createdAt}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              ),
              if (!isOpen) ...<Widget>[
                const Divider(height: 18, color: AppTheme.borderSubtle),
                if (konflik.kategoriTemuan != null)
                  Text(
                    'Kategori: ${konflik.kategoriTemuan!.label}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                if (konflik.qtyFisikAktual != null)
                  Text(
                    'Qty Fisik Aktual: ${konflik.qtyFisikAktual}',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                if ((konflik.alasanRekonsiliasi ?? '').isNotEmpty)
                  Text(
                    'Alasan: ${konflik.alasanRekonsiliasi}',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                if ((konflik.hasilInvestigasi ?? '').isNotEmpty)
                  Text(
                    'Investigasi: ${konflik.hasilInvestigasi}',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                if ((konflik.namaApoteker ?? '').isNotEmpty)
                  Text(
                    'Apoteker: ${konflik.namaApoteker}'
                    "${konflik.waktuVerifikasiApj == null ? '' : ' · Verifikasi pada ${konflik.waktuVerifikasiApj}'}"
                    ' (SIPA: ${konflik.nomorSipa ?? '-'})',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
              if (isOpen && konflik.buktiDitahan)
                TextButton(onPressed: () => _catatTahan(konflik),
                    child: const Text('Catat pemeriksaan APJ')),
              if (isOpen && konflik.buktiDitahan)
                TextButton(
                  onPressed: () => setState(() => _showCompleted = true),
                  child: const Text('Lihat riwayat bukti'),
                ),
              if (isOpen && !konflik.buktiDitahan && !konflik.menungguBuktiRefund &&
                  !konflik.menungguBuktiRetur) ...<Widget>[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () => _openResolveDialog(konflik),
                    icon: const Icon(Icons.assignment_turned_in_outlined),
                    label: Text(
                      konflik.isKelebihanRefundRetur ||
                              konflik.isBuktiRefundReturTidakKonsisten
                          ? 'Catat Hasil Pemeriksaan'
                          : konflik.isKelebihanCicilanTempo || konflik.isReturPiutang
                          ? 'Catat Penyelesaian'
                          : konflik.tipeKonflik ==
                              TipeKonflikSync.konflikSaldoAwalNominal
                          ? 'Buat Jurnal Koreksi Saldo Awal'
                          : konflik.tipeKonflik ==
                                  TipeKonflikSync.periodeTertutup
                              ? 'Repost Jurnal ke Periode Terbuka'
                              : konflik.tipeKonflik.requiresStockReconciliation &&
                                  konflik.batchId != null
                              ? 'Buat Berita Acara Rekonsiliasi'
                              : 'Selesaikan Konflik Atribut',
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ReconcileStockDialog extends StatefulWidget {
  const _ReconcileStockDialog({
    required this.konflik,
    required this.syncRepository,
  });

  final SyncKonflik konflik;
  final SyncRepository syncRepository;

  @override
  State<_ReconcileStockDialog> createState() => _ReconcileStockDialogState();
}

class _ReconcileStockDialogState extends State<_ReconcileStockDialog> {
  final _formKey = GlobalKey<FormState>();
  final _qtyCtrl = TextEditingController(text: '0');
  final _qtyKarantinaCtrl = TextEditingController();
  final _alasanCtrl = TextEditingController();
  final _investigasiCtrl = TextEditingController();
  final _apjCtrl = TextEditingController();
  final _sipaCtrl = TextEditingController();
  final _petugasCtrl = TextEditingController(text: 'Owner');

  KategoriTemuanSync _kategori = KategoriTemuanSync.selisihAdministratifSync;
  bool _isSaving = false;
  bool _qtyEditedByUser = false;
  bool _karantinaEditedByUser = false;
  ({int saldoAktif, int saldoKarantina})? _currentBalances;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadCurrentBalances();
  }

  Future<void> _loadCurrentBalances() async {
    final batchId = widget.konflik.batchId;
    if (batchId == null || batchId.isEmpty) return;
    try {
      final balances =
          await widget.syncRepository.getBatchCurrentBalances(batchId);
      if (!mounted || balances == null) return;
      setState(() {
        _currentBalances = balances;
        if (!_qtyEditedByUser && balances.saldoAktif > 0) {
          _qtyCtrl.text = '${balances.saldoAktif}';
        }
        if (!_karantinaEditedByUser && balances.saldoKarantina < 0) {
          _qtyKarantinaCtrl.text = '0';
        }
      });
    } catch (_) {
      // Tetap izinkan input manual bila pembacaan saldo gagal.
    }
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _qtyKarantinaCtrl.dispose();
    _alasanCtrl.dispose();
    _investigasiCtrl.dispose();
    _apjCtrl.dispose();
    _sipaCtrl.dispose();
    _petugasCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) return;
    final qty = int.parse(_qtyCtrl.text.trim());
    final qtyKarantinaText = _qtyKarantinaCtrl.text.trim();
    final qtyKarantina = qtyKarantinaText.isEmpty
        ? null
        : int.parse(qtyKarantinaText);
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await widget.syncRepository.selesaikanRekonsiliasiStok(
        konflikId: widget.konflik.id,
        qtyFisikAktual: qty,
        qtyKarantinaAktual: qtyKarantina,
        kategoriTemuan: _kategori,
        alasanRekonsiliasi: _alasanCtrl.text,
        hasilInvestigasi: _investigasiCtrl.text,
        namaApoteker: _apjCtrl.text,
        nomorSipa: _sipaCtrl.text,
        petugas: _petugasCtrl.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _isSaving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal menyimpan Berita Acara: $e';
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isTerkendali = widget.konflik.isObatTerkendali;
    final showOfficialReportBanner =
        _kategori == KategoriTemuanSync.kehilanganFisikTerkonfirmasi &&
            isTerkendali;

    final dialog = AlertDialog(
      scrollable: true,
      title: const Text('Berita Acara Rekonsiliasi Sync'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              widget.konflik.ringkasan,
              style: const TextStyle(fontSize: 13),
            ),
            if (_currentBalances != null) ...<Widget>[
              const SizedBox(height: 8),
              InfoBannerBox(
                icon: Icons.inventory_2_outlined,
                text:
                    'Saldo tercatat saat ini: Aktif ${_currentBalances!.saldoAktif}, Karantina ${_currentBalances!.saldoKarantina} satuan dasar.',
              ),
            ],
            const SizedBox(height: 12),
            TextFormField(
              key: const Key('reconcile_qty_aktif'),
              controller: _qtyCtrl,
              keyboardType: TextInputType.number,
              onChanged: (_) => _qtyEditedByUser = true,
              decoration: const InputDecoration(
                labelText: 'Qty Fisik Aktual (Satuan Dasar) *',
              ),
              validator: (val) {
                final parsed = int.tryParse((val ?? '').trim());
                if (parsed == null || parsed < 0) {
                  return 'Masukkan angka bulat >= 0.';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              key: const Key('reconcile_qty_karantina'),
              controller: _qtyKarantinaCtrl,
              keyboardType: TextInputType.number,
              onChanged: (_) => _karantinaEditedByUser = true,
              decoration: const InputDecoration(
                labelText: 'Qty Karantina Aktual (opsional)',
                helperText:
                    'Isi bila saldo karantina batch ikut dikoreksi pada BA ini.',
              ),
              validator: (val) {
                final raw = (val ?? '').trim();
                if (raw.isEmpty) return null;
                final parsed = int.tryParse(raw);
                if (parsed == null || parsed < 0) {
                  return 'Masukkan angka bulat >= 0 atau kosongkan.';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            const Text(
              'Kategori Temuan:',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: <Widget>[
                ChoiceChip(
                  label: const Text('Selisih Administratif Sync'),
                  selected: _kategori ==
                      KategoriTemuanSync.selisihAdministratifSync,
                  onSelected: (_) => setState(
                    () => _kategori =
                        KategoriTemuanSync.selisihAdministratifSync,
                  ),
                ),
                ChoiceChip(
                  label: const Text('Kehilangan Fisik Terkonfirmasi'),
                  selected: _kategori ==
                      KategoriTemuanSync.kehilanganFisikTerkonfirmasi,
                  onSelected: (_) => setState(
                    () => _kategori =
                        KategoriTemuanSync.kehilanganFisikTerkonfirmasi,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (showOfficialReportBanner)
              const InfoBannerBox(
                isWarning: true,
                icon: Icons.gavel_outlined,
                text:
                    'Wajib Lapor Resmi: PerBPOM 12/2025 Pasal 10 mewajibkan laporan kehilangan OOT ke Kepala BPOM (bila pencurian/kejahatan maks. 5 hari kerja disertai BA & bukti laporan polisi; investigasi & CAPA maks. 1 bulan). Untuk NPP berlaku arsip & laporan bulanan SIPNAP sesuai Permenkes 5/2023 Pasal 86-88 paling lambat tanggal 10 bulan berikutnya.',
              )
            else
              const InfoBannerBox(
                icon: Icons.fact_check_outlined,
                text:
                    'Selisih hitung/batch karena sync offline dicatat ke Berita Acara internal tanpa memicu klaim pelaporan kehilangan fisik palsu.',
              ),
            const SizedBox(height: 10),
            TextFormField(
              key: const Key('reconcile_alasan'),
              controller: _alasanCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Alasan & Penjelasan Rekonsiliasi *',
              ),
              validator: (val) => (val ?? '').trim().isEmpty
                  ? 'Alasan rekonsiliasi wajib diisi.'
                  : null,
            ),
            const SizedBox(height: 10),
            TextFormField(
              key: const Key('reconcile_investigasi'),
              controller: _investigasiCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: isTerkendali
                    ? 'Hasil Investigasi & CAPA *'
                    : 'Hasil Investigasi (Opsional)',
              ),
              validator: isTerkendali
                  ? (val) => (val ?? '').trim().isEmpty
                      ? 'Hasil investigasi wajib diisi untuk obat terkendali.'
                      : null
                  : null,
            ),
            const SizedBox(height: 10),
            TextFormField(
              key: const Key('reconcile_apj'),
              controller: _apjCtrl,
              decoration: InputDecoration(
                labelText: isTerkendali
                    ? 'Nama Apoteker (APJ) *'
                    : 'Nama Apoteker (Opsional)',
              ),
              validator: isTerkendali
                  ? (val) => (val ?? '').trim().isEmpty
                      ? 'Nama Apoteker wajib diisi untuk obat terkendali.'
                      : null
                  : null,
            ),
            const SizedBox(height: 10),
            TextFormField(
              key: const Key('reconcile_sipa'),
              controller: _sipaCtrl,
              decoration: InputDecoration(
                labelText: isTerkendali
                    ? 'Nomor SIPA *'
                    : 'Nomor SIPA (Opsional)',
              ),
              validator: isTerkendali
                  ? (val) => (val ?? '').trim().isEmpty
                      ? 'Nomor SIPA wajib diisi untuk obat terkendali.'
                      : null
                  : null,
            ),
            const SizedBox(height: 10),
            TextFormField(
              key: const Key('reconcile_petugas'),
              controller: _petugasCtrl,
              decoration: const InputDecoration(labelText: 'Petugas'),
            ),
            if (_error != null) ...<Widget>[
              const SizedBox(height: 10),
              InfoBannerBox(
                isWarning: true,
                icon: Icons.error_outline,
                text: _error!,
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        ElevatedButton(
          onPressed: _isSaving ? null : _submit,
          child: Text(_isSaving ? 'Menyimpan...' : 'Simpan Berita Acara'),
        ),
      ],
    );
    return PopScope(canPop: !_isSaving, child: dialog);
  }
}

class _ReconcileKoreksiSaldoAwalDialog extends StatefulWidget {
  const _ReconcileKoreksiSaldoAwalDialog({
    required this.konflik,
    required this.syncRepository,
  });

  final SyncKonflik konflik;
  final SyncRepository syncRepository;

  @override
  State<_ReconcileKoreksiSaldoAwalDialog> createState() =>
      _ReconcileKoreksiSaldoAwalDialogState();
}

class _ReconcileKoreksiSaldoAwalDialogState
    extends State<_ReconcileKoreksiSaldoAwalDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nominalCtrl = TextEditingController();
  final _alasanCtrl = TextEditingController();
  List<Map<String, Object?>> _apjList = const <Map<String, Object?>>[];
  String? _aktorId;
  bool _isSaving = false;
  bool _memuatApj = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _muatApj();
  }

  Future<void> _muatApj() async {
    try {
      final list = await widget.syncRepository.listAkunApjAktif();
      if (!mounted) return;
      setState(() {
        _apjList = list;
        _aktorId = list.isEmpty ? null : (list.first['id'] as String?);
        _memuatApj = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat daftar APJ: $e';
        _memuatApj = false;
      });
    }
  }

  @override
  void dispose() {
    _nominalCtrl.dispose();
    _alasanCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) return;
    final aktorId = _aktorId;
    if (aktorId == null || aktorId.isEmpty) {
      setState(() => _error = 'Pilih APJ yang membuat jurnal koreksi.');
      return;
    }
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await widget.syncRepository.buatJurnalKoreksiSaldoAwalDariKonflik(
        konflikId: widget.konflik.id,
        aktorId: aktorId,
        nominalBaru: int.parse(_nominalCtrl.text.trim()),
        alasan: _alasanCtrl.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _isSaving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal membuat jurnal koreksi: $e';
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isSaving,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Buat Jurnal Koreksi Saldo Awal'),
        content: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Baris saldo awal yang sudah final tidak diubah. Selisih '
                'nilai lama dan nilai baru diposting sebagai jurnal '
                'koreksi seimbang, sehingga Neraca ikut berubah.',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _nominalCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Nominal baru (Rupiah) *',
                ),
                validator: (v) {
                  final n = int.tryParse((v ?? '').trim());
                  if (n == null || n < 0) return 'Nominal berupa angka >= 0';
                  return null;
                },
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _alasanCtrl,
                decoration: const InputDecoration(
                  labelText: 'Alasan koreksi *',
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Wajib diisi' : null,
              ),
              const SizedBox(height: 10),
              if (_memuatApj)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: CircularProgressIndicator(),
                )
              else if (_apjList.isEmpty)
                const Text(
                  'Belum ada akun APJ aktif. Tambahkan APJ di Pengguna '
                  'sebelum membuat jurnal koreksi.',
                  style: TextStyle(fontSize: 12.5),
                )
              else
                DropdownButtonFormField<String>(
                  initialValue: _aktorId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'APJ pembuat jurnal *',
                  ),
                  items: _apjList
                      .map(
                        (a) => DropdownMenuItem<String>(
                          value: a['id'] as String,
                          child: Text(
                            '${a['nama']} · SIPA ${a['nomor_sipa'] ?? '-'}',
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => _aktorId = v),
                  validator: (v) =>
                      (v == null || v.isEmpty) ? 'Pilih APJ' : null,
                ),
              if (_error != null) ...<Widget>[
                const SizedBox(height: 10),
                InfoBannerBox(
                  isWarning: true,
                  icon: Icons.error_outline,
                  text: _error!,
                ),
              ],
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: _isSaving ? null : _submit,
            child: Text(_isSaving ? 'Menyimpan...' : 'Posting Jurnal Koreksi'),
          ),
        ],
      ),
    );
  }
}

class _ReconcileNonStockDialog extends StatefulWidget {
  const _ReconcileNonStockDialog({
    required this.konflik,
    required this.syncRepository,
  });

  final SyncKonflik konflik;
  final SyncRepository syncRepository;

  @override
  State<_ReconcileNonStockDialog> createState() =>
      _ReconcileNonStockDialogState();
}

class _ReconcileNonStockDialogState extends State<_ReconcileNonStockDialog> {
  late final _detail = widget.konflik.isKelebihanCicilanTempo
      ? jsonDecode(widget.konflik.detailJson ?? '{}') as Map
      : const {};
  bool get _refund => _detail['total_kelebihan'] != null;
  late final _akun = widget.syncRepository.listAkunApjAktif();
  final _pin = TextEditingController();
  final _nominal = TextEditingController();
  final _ref = TextEditingController();
  String? _asal;
  String? _aktor;
  String? _metode;

  final _formKey = GlobalKey<FormState>();
  final _alasanCtrl = TextEditingController();
  final _investigasiCtrl = TextEditingController();
  final _apjCtrl = TextEditingController();
  final _sipaCtrl = TextEditingController();
  bool _isSaving = false;
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    _nominal.dispose();
    _ref.dispose();
    _alasanCtrl.dispose();
    _investigasiCtrl.dispose();
    _apjCtrl.dispose();
    _sipaCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      BuktiKeluarTempo? bukti;
      if (_refund) {
        final akses = await widget.syncRepository.pengguna.verifikasiAksesLaporan(
            penggunaId: _aktor!, pin: _pin.text);
        if (!mounted) return;
        bukti = (
          transaksiId: _detail['transaksi_id'] as String,
          pembayaranId: _asal!, nominal: int.tryParse(_nominal.text.trim()) ?? 0,
          metode: _metode!, referensi: _ref.text, apj: akses,
        );
      }
      await widget.syncRepository.selesaikanKonflikNonStok(
        buktiKeluar: bukti,
        konflikId: widget.konflik.id,
        alasanRekonsiliasi: _alasanCtrl.text,
        hasilInvestigasi: _investigasiCtrl.text,
        namaApoteker: _apjCtrl.text,
        nomorSipa: _sipaCtrl.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _isSaving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal menyelesaikan konflik: $e';
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isTerkendali = widget.konflik.isObatTerkendali;
    return PopScope(
      canPop: !_isSaving,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          widget.konflik.isKelebihanRefundRetur ||
                  widget.konflik.isBuktiRefundReturTidakKonsisten
              ? 'Catat Hasil Pemeriksaan Retur Tempo'
              : widget.konflik.isKelebihanCicilanTempo
              ? 'Catat Penyelesaian Kelebihan Cicilan'
              : widget.konflik.isReturPiutang
                  ? 'Catat Penyelesaian Retur Tempo'
                  : 'Selesaikan Konflik Atribut',
        ),
      content: SizedBox(
        width: 440,
        child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  widget.konflik.ringkasan,
                  style: const TextStyle(fontSize: 13),
                ),
                if (_refund) ...[
                  const SizedBox(height: 12),
                  const Text('Hanya catat uang yang sudah keluar. Tidak ada transfer otomatis.'),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Pembayaran asal'),
                    items: [
                      for (final p in _detail['pembayaran'] as List)
                        DropdownMenuItem<String>(
                          value: p['id'] as String,
                          child: Text("${p['nomor_referensi'] ?? p['id']} · ${formatRupiah(p['nominal'] as int)}"),
                        ),
                    ],
                    onChanged: (v) => _asal = v,
                    validator: (v) => v == null ? 'Pilih pembayaran asal.' : null,
                  ),
                  TextFormField(
                    controller: _nominal, keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Nominal keluar (Rp)'),
                    validator: (v) {
                      final n = int.tryParse(v?.trim() ?? '');
                      return n == null || n <= 0 || n > (_detail['selisih_refund'] as int)
                          ? 'Isi Rupiah bulat positif hingga sebesar sisa.' : null;
                    },
                  ),
                  DropdownButtonFormField<String>(
                    decoration: const InputDecoration(labelText: 'Metode pengembalian'),
                    items: [
                      for (final m in ['Kas', 'Bank'])
                        DropdownMenuItem(value: m, child: Text(m)),
                    ],
                    onChanged: (v) => _metode = v,
                    validator: (v) => v == null ? 'Pilih metode.' : null,
                  ),
                  TextFormField(
                    controller: _ref,
                    decoration: const InputDecoration(labelText: 'Referensi kas/bank unik'),
                    validator: (v) => (v ?? '').trim().isEmpty ? 'Isi referensi.' : null,
                  ),
                  FutureBuilder<List<Map<String, Object?>>>(
                    future: _akun,
                    builder: (_, snapshot) => DropdownButtonFormField<String>(
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'APJ pemeriksa'),
                      items: [
                        for (final a in snapshot.data ?? const <Map<String, Object?>>[])
                          DropdownMenuItem(value: a['id'] as String, child: Text(a['nama'] as String)),
                      ],
                      onChanged: (v) => _aktor = v,
                      validator: (v) => v == null ? 'Pilih APJ aktif.' : null,
                    ),
                  ),
                  TextFormField(
                    controller: _pin, obscureText: true, keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'PIN konfirmasi APJ'),
                    validator: (v) => (v ?? '').isEmpty ? 'Masukkan PIN APJ.' : null,
                  ),
                ] else if (widget.konflik.isKelebihanCicilanTempo ||
                    widget.konflik.isReturPiutang)
                  const Text(
                    'Tindakan ini hanya menyimpan catatan pemeriksaan.',
                    style: TextStyle(fontSize: 13),
                  ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _alasanCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Keputusan / Catatan Verifikasi *',
                  ),
                  validator: (val) => (val ?? '').trim().isEmpty
                      ? 'Catatan verifikasi wajib diisi.'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _investigasiCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Detail Tindak Lanjut (Opsional)',
                  ),
                ),
                if (isTerkendali) ...<Widget>[
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _apjCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nama Apoteker (APJ) *',
                    ),
                    validator: (val) => (val ?? '').trim().isEmpty
                        ? 'Nama Apoteker wajib diisi.'
                        : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _sipaCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nomor SIPA *',
                    ),
                    validator: (val) => (val ?? '').trim().isEmpty
                        ? 'Nomor SIPA wajib diisi.'
                        : null,
                  ),
                ],
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 10),
                  InfoBannerBox(
                    isWarning: true,
                    icon: Icons.error_outline,
                    text: _error!,
                  ),
                ],
              ],
            ),
          ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        ElevatedButton(
          onPressed: _isSaving ? null : _submit,
          child: Text(_isSaving ? 'Menyimpan...' : _refund ? 'Konfirmasi uang keluar' : 'Tandai Selesai'),
        ),
      ],
      ),
    );
  }
}

class _ReconcilePeriodeTertutupDialog extends StatefulWidget {
  const _ReconcilePeriodeTertutupDialog({
    required this.konflik,
    required this.syncRepository,
  });

  final SyncKonflik konflik;
  final SyncRepository syncRepository;

  @override
  State<_ReconcilePeriodeTertutupDialog> createState() =>
      _ReconcilePeriodeTertutupDialogState();
}

class _ReconcilePeriodeTertutupDialogState
    extends State<_ReconcilePeriodeTertutupDialog> {
  final _formKey = GlobalKey<FormState>();
  final _alasanCtrl = TextEditingController();
  final _aktorCtrl = TextEditingController();
  List<({String id, String kode, String tanggalAkhir})> _periodeTerbuka =
      const <({String id, String kode, String tanggalAkhir})>[];
  String? _periodeTujuanId;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPeriode();
  }

  @override
  void dispose() {
    _alasanCtrl.dispose();
    _aktorCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPeriode() async {
    try {
      final periode = await widget.syncRepository.listPeriodeTerbuka();
      if (!mounted) return;
      setState(() {
        _periodeTerbuka = periode;
        _periodeTujuanId = periode.isEmpty ? null : periode.first.id;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Gagal memuat periode terbuka: $e');
    }
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) return;
    if (_periodeTujuanId == null) return;
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await widget.syncRepository.selesaikanKonflikPeriodeTertutup(
        konflikId: widget.konflik.id,
        periodeTujuanId: _periodeTujuanId!,
        alasanRekonsiliasi: _alasanCtrl.text,
        aktorId: _aktorCtrl.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _isSaving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal menyelesaikan konflik: $e';
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isSaving,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Repost Jurnal ke Periode Terbuka'),
        content: Form(
              key: _formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    widget.konflik.ringkasan,
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  if (_periodeTerbuka.isEmpty)
                    const InfoBannerBox(
                      isWarning: true,
                      icon: Icons.event_busy_outlined,
                      text:
                          'Tidak ada periode terbuka. Buka periode berikutnya dulu sebelum repost.',
                    )
                  else
                    DropdownButtonFormField<String>(
                      key: const Key('reconcile_periode_tujuan'),
                      initialValue: _periodeTujuanId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Periode Tujuan (terbuka) *',
                      ),
                      items: <DropdownMenuItem<String>>[
                        for (final p in _periodeTerbuka)
                          DropdownMenuItem<String>(
                            value: p.id,
                            child: Text(p.kode),
                          ),
                      ],
                      onChanged: (val) => setState(() => _periodeTujuanId = val),
                      validator: (val) =>
                          val == null ? 'Periode tujuan wajib dipilih.' : null,
                    ),
                  const SizedBox(height: 10),
                  TextFormField(
                    key: const Key('reconcile_alasan_periode'),
                    controller: _alasanCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Keputusan / Catatan Verifikasi *',
                    ),
                    validator: (val) => (val ?? '').trim().isEmpty
                        ? 'Catatan verifikasi wajib diisi.'
                        : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    key: const Key('reconcile_aktor_periode'),
                    controller: _aktorCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nama Petugas (APJ) *',
                    ),
                    validator: (val) => (val ?? '').trim().isEmpty
                        ? 'Nama petugas wajib diisi.'
                        : null,
                  ),
                  if (_error != null) ...<Widget>[
                    const SizedBox(height: 10),
                    InfoBannerBox(
                      isWarning: true,
                      icon: Icons.error_outline,
                      text: _error!,
                    ),
                  ],
                ],
              ),
            ),
        actions: <Widget>[
          TextButton(
            onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: (_isSaving || _periodeTerbuka.isEmpty) ? null : _submit,
            child: Text(_isSaving ? 'Menyimpan...' : 'Repost Jurnal'),
          ),
        ],
      ),
    );
  }
}

class _RekonsiliasiSetoranScreen extends StatefulWidget {
  const _RekonsiliasiSetoranScreen({required this.syncRepository});

  final SyncRepository syncRepository;

  @override
  State<_RekonsiliasiSetoranScreen> createState() =>
      _RekonsiliasiSetoranScreenState();
}

class _RekonsiliasiSetoranScreenState extends State<_RekonsiliasiSetoranScreen> {
  AksesLaporan? _akses;
  Future<List<Map<String, Object?>>>? _bukti;

  void _muat(AksesLaporan akses) {
    setState(() {
      _akses = akses;
      _bukti = widget.syncRepository.konsinyasi.buktiSetoranUntukApj(akses);
    });
  }

  Future<void> _putusan(
    Map<String, Object?> row,
    List<Map<String, Object?>> rows, {
    required bool ganda,
  }) async {
    final akses = _akses!;
    final pembanding = rows.where((calon) =>
        calon['supplier_id'] == row['supplier_id'] &&
        calon['referensi'] == row['referensi'] &&
        calon['status_setoran'] == 'efektif' &&
        calon['tindakan'] == null).singleOrNull;
    final ringkasanPembanding = pembanding == null || pembanding['id'] == row['id']
        ? ''
        : "\nPembanding yang sudah dihitung ${formatRupiah(pembanding['nominal'] as int)}"
          " · Jurnal ${pembanding['nomor_jurnal']}";
    await showDialog<bool>(
      context: context,
      builder: (_) => _KeputusanSetoranDialog(
        judul: ganda ? 'Koreksi Setoran Ganda' : 'Sahkan Pembayaran Terpisah',
        ringkasan: "${row['no_bukti']} · ${formatRupiah(row['nominal'] as int)} · "
            "Jurnal ${row['nomor_jurnal']}$ringkasanPembanding",
        simpan: (bukti, alasan) => widget.syncRepository.konsinyasi.putuskanSetoran(
          akses: akses, setoranId: row['id'] as String,
          ganda: ganda, bukti: bukti, alasan: alasan,
          pembandingDiperiksa: (id: pembanding?['id'] as String?),
        ),
      ),
    );
    if (mounted) _muat(akses);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Bukti Bank Konsinyasi')),
    body: _akses == null
        ? AksesLaporanPrompt(
            namaLaporan: 'Bukti Bank Konsinyasi',
            repository: widget.syncRepository.pengguna,
            onVerified: _muat,
          )
        : FutureBuilder<List<Map<String, Object?>>>(
            future: _bukti,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: TextButton(
                  onPressed: () => setState(() {
                    _akses = null;
                    _bukti = null;
                  }),
                  child: Text('${snapshot.error} Verifikasi ulang.'),
                ));
              }
              final rows = snapshot.data!;
              if (rows.isEmpty) {
                return const Center(child: Text('Semua bukti bank sudah diperiksa.'));
              }
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text(
                    'Cocokkan setiap catatan dengan mutasi bank. Gunakan Perangkat Utama '
                    'untuk mencatat keputusan lalu jalankan sinkronisasi.',
                  ),
                  for (final row in rows)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("${row['nama_supplier']} · Bukti ${row['no_bukti']}"),
                            Text("${formatRupiah(row['nominal'] as int)} · ${row['petugas']}"),
                            Text("${row['created_at']} · Jurnal ${row['nomor_jurnal']}"),
                            Text(row['status_setoran'] == 'ditahan'
                                ? 'Menunggu rekonsiliasi. Nomor bukti sama. '
                                    '${formatRupiah(row['nominal'] as int)} belum mengurangi '
                                    'sisa setoran atau masuk ke pengeluaran bank.'
                                : 'Dihitung dalam saldo'),
                            if (row['tindakan'] == null)
                              Wrap(children: [
                                TextButton(
                                  onPressed: () => _putusan(row, rows, ganda: true),
                                  child: const Text('Koreksi Ganda'),
                                ),
                                if (row['status_setoran'] == 'ditahan')
                                  TextButton(
                                    onPressed: () => _putusan(row, rows, ganda: false),
                                    child: const Text('Sahkan Terpisah'),
                                  ),
                              ]),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
  );
}

class _KeputusanSetoranDialog extends StatefulWidget {
  const _KeputusanSetoranDialog({
    required this.judul,
    required this.ringkasan,
    required this.simpan,
  });

  final String judul;
  final String ringkasan;
  final Future<void> Function(String, String) simpan;

  @override
  State<_KeputusanSetoranDialog> createState() => _KeputusanSetoranDialogState();
}

class _KeputusanSetoranDialogState extends State<_KeputusanSetoranDialog> {
  final _bukti = TextEditingController();
  final _alasan = TextEditingController();
  String? _error;
  bool _sibuk = false;

  @override
  void dispose() {
    _bukti.dispose();
    _alasan.dispose();
    super.dispose();
  }

  Future<void> _simpan() async {
    setState(() {
      _sibuk = true;
      _error = null;
    });
    try {
      await widget.simpan(_bukti.text, _alasan.text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _sibuk = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.judul),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.ringkasan),
        TextField(
          controller: _bukti, enabled: !_sibuk,
          decoration: const InputDecoration(labelText: 'Bukti pemeriksaan bank'),
        ),
        TextField(
          controller: _alasan, enabled: !_sibuk,
          decoration: const InputDecoration(labelText: 'Alasan keputusan'),
        ),
        if (_error != null) Text(_error!),
      ],
    ),
    actions: [
      TextButton(
        onPressed: _sibuk ? null : () => Navigator.of(context).pop(),
        child: const Text('Batal'),
      ),
      FilledButton(
        onPressed: _sibuk ? null : _simpan,
        child: const Text('Simpan Keputusan'),
      ),
    ],
  );
}
