import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../data/repositories/rak_repository.dart';
import '../../data/repositories/stok_repository.dart';
import '../../domain/enums/farmasi_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/obat.dart';
import '../../domain/utils/fefo_allocator.dart';
import '../../domain/utils/satuan_converter.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';
import '../widgets/sticky_save_bar.dart';

class StokKeluarFefoScreen extends StatefulWidget {
  const StokKeluarFefoScreen({
    super.key,
    required this.obatWithSatuan,
    required this.stokRepository,
    this.rakRepository,
    this.clock,
  });

  final ObatWithSatuan obatWithSatuan;
  final StokRepository stokRepository;
  final RakRepository? rakRepository;
  final DateTime Function()? clock;

  @override
  State<StokKeluarFefoScreen> createState() => _StokKeluarFefoScreenState();
}

class _StokKeluarFefoScreenState extends State<StokKeluarFefoScreen> {
  final _formKey = GlobalKey<FormState>();
  final _qtyController = TextEditingController(text: '1');
  final _noDokumenController = TextEditingController();
  final _tujuanController = TextEditingController();
  final _catatanController = TextEditingController();

  bool _rakTerkunci = true;
  String? _namaRak;

  JenisMutasi _jenisMutasi = JenisMutasi.pemakaianRacikan;
  late SatuanObat _selectedSatuan;
  FefoAllocationPreview? _preview;
  bool _loadingPreview = false;
  bool _previewPending = false;
  bool _isSaving = false;
  String? _errorMessage;
  String? _previewError;
  int _previewSeq = 0;
  Timer? _previewDebounce;

  List<SatuanObat> get _satuanList => widget.obatWithSatuan.satuanList;
  Obat get _obat => widget.obatWithSatuan.obat;

  @override
  void initState() {
    super.initState();
    _selectedSatuan = _satuanList.firstWhere(
      (s) => s.isSatuanJualDefault,
      orElse: () => _satuanList.first,
    );
    _loadRak();
    _refreshPreview();
  }

  Future<void> _loadRak() async {
    final repo = widget.rakRepository;
    final rakId = _obat.rakId;
    if (rakId == null || rakId.trim().isEmpty) {
      // NPP tanpa rak sama sekali juga wajib diperingatkan.
      if (mounted) {
        setState(() {
          _namaRak = null;
          _rakTerkunci = false;
        });
      }
      return;
    }
    if (repo == null) return;
    final rak = await repo.getRakById(rakId);
    if (!mounted) return;
    if (rak == null) {
      setState(() {
        _namaRak = null;
        _rakTerkunci = false;
      });
      return;
    }
    setState(() {
      _namaRak = rak.nama;
      _rakTerkunci = rak.isLemariTerkunci;
    });
  }

  @override
  void dispose() {
    _previewDebounce?.cancel();
    _qtyController.dispose();
    _noDokumenController.dispose();
    _tujuanController.dispose();
    _catatanController.dispose();
    super.dispose();
  }

  void _schedulePreviewRefresh() {
    _previewDebounce?.cancel();
    setState(() => _previewPending = true);
    _previewDebounce = Timer(
      const Duration(milliseconds: 180),
      _refreshPreview,
    );
  }

  Future<void> _refreshPreview() async {
    final reqSeq = ++_previewSeq;
    final qty = int.tryParse(_qtyController.text.trim());
    if (qty == null || qty <= 0) {
      setState(() {
        _preview = null;
        _previewError = null;
        _loadingPreview = false;
        _previewPending = false;
      });
      return;
    }
    setState(() {
      _loadingPreview = true;
      _previewPending = false;
      _previewError = null;
    });
    try {
      final preview = await widget.stokRepository.previewKeluarFefo(
        obatId: _obat.id,
        satuan: _selectedSatuan,
        qtyInput: qty,
        hariIni: (widget.clock ?? DateTime.now)(),
      );
      if (!mounted || reqSeq != _previewSeq) return;
      setState(() {
        _preview = preview;
        _previewError = null;
        _loadingPreview = false;
        _previewPending = false;
      });
    } catch (e) {
      if (!mounted || reqSeq != _previewSeq) return;
      setState(() {
        _preview = null;
        _previewError = 'Gagal memuat pratinjau FEFO: $e';
        _loadingPreview = false;
        _previewPending = false;
      });
    }
  }

  Future<void> _simpan() async {
    if (_isSaving || _previewPending || _loadingPreview) return;
    setState(() => _errorMessage = null);
    if (!_formKey.currentState!.validate()) return;

    try {
      final qtyInput = int.tryParse(_qtyController.text.trim()) ?? 0;
      setState(() => _isSaving = true);
      await widget.stokRepository.catatKeluarFefo(
        obatId: _obat.id,
        jenisMutasi: _jenisMutasi,
        satuan: _selectedSatuan,
        qtyInput: qtyInput,
        noDokumenRef: _noDokumenController.text,
        sumberAtauTujuan: _tujuanController.text,
        catatan: _catatanController.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on InsufficientStockException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _isSaving = false;
      });
      await _refreshPreview();
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _isSaving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Gagal mencatat keluar FEFO: $e';
        _isSaving = false;
      });
    }
  }

  Widget _responsivePair(BuildContext context, Widget first, Widget second) {
    final narrow = MediaQuery.sizeOf(context).width < 380 ||
        MediaQuery.textScalerOf(context).scale(1) > 1.15;
    if (narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[first, const SizedBox(height: 12), second],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(child: first),
        const SizedBox(width: 10),
        Expanded(child: second),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final qty = int.tryParse(_qtyController.text.trim()) ?? 0;
    final qtyDasar = qty > 0
        ? konversiKeSatuanDasar(
            qtyInput: qty,
            faktorKeDasar: _selectedSatuan.faktorKeDasar,
          )
        : null;
    final jenisFefoOptions = JenisMutasi.values
        .where((j) => j.isManualFefoAllowed)
        .toList();

    return PopScope(
      canPop: !_isSaving,
      child: Scaffold(
        backgroundColor: AppTheme.canvasBg,
        appBar: AppBar(
          title: const Text('Keluar Stok (FEFO)'),
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: _isSaving ? null : () => Navigator.of(context).maybePop(),
          ),
        ),
        bottomNavigationBar: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: StickySaveBar(
            label: 'Konfirmasi Keluar FEFO',
            isSaving: _isSaving,
            enabled: !_loadingPreview &&
                !_previewPending &&
                _previewError == null &&
                (_preview?.cukup ?? false),
            onPressed: _simpan,
          ),
        ),
        body: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
            children: <Widget>[
              Text(
                _obat.namaObat,
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              if (!_obat.statusDijual) ...<Widget>[
                const InfoBannerBox(
                  isWarning: true,
                  icon: Icons.block,
                  text:
                      'Obat ini berstatus Tidak Dijual. Jalur keluar FEFO manual hanya untuk pemakaian racikan/internal; penjualan tetap melalui modul Kasir.',
                ),
                const SizedBox(height: 12),
              ] else ...<Widget>[
                const InfoBannerBox(
                  icon: Icons.info_outline,
                  text:
                      'Jalur keluar FEFO manual hanya untuk pemakaian racikan / internal. Penjualan ke pasien wajib melalui modul Kasir.',
                ),
                const SizedBox(height: 12),
              ],
              if (_obat.golonganObat.isNpp && !_rakTerkunci) ...<Widget>[
                InfoBannerBox(
                  isWarning: true,
                  icon: Icons.lock_open_outlined,
                  text: _namaRak == null
                      ? 'Obat NPP ini belum ditempatkan di rak lemari terkunci. '
                          'Segera rapikan penyimpanan sebelum keluar stok.'
                      : 'Obat NPP ini berada di rak $_namaRak yang bukan lemari '
                          'terkunci. Segera pindahkan ke lemari terkunci.',
                ),
                const SizedBox(height: 12),
              ],
              if (_errorMessage != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: InfoBannerBox(
                    text: _errorMessage!,
                    isWarning: true,
                    icon: Icons.error_outline,
                  ),
                )
              else
                const SizedBox.shrink(),
              DropdownButtonFormField<JenisMutasi>(
                key: ValueKey<JenisMutasi>(_jenisMutasi),
                initialValue: _jenisMutasi,
                isExpanded: true,
                decoration:
                    const InputDecoration(labelText: 'Jenis Mutasi Keluar FEFO'),
                items: jenisFefoOptions.map((j) {
                  final disabled =
                      j == JenisMutasi.penjualanDispensing && !_obat.statusDijual;
                  return DropdownMenuItem<JenisMutasi>(
                    value: j,
                    enabled: !disabled,
                    child: Text(
                      disabled ? '${j.label} (Tidak Dijual)' : j.label,
                      style: disabled
                          ? const TextStyle(color: AppTheme.textSecondary)
                          : null,
                    ),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val == null) return;
                  if (val == JenisMutasi.penjualanDispensing &&
                      !_obat.statusDijual) {
                    return;
                  }
                  setState(() => _jenisMutasi = val);
                },
              ),
              const SizedBox(height: 12),
              _responsivePair(
                context,
                DropdownButtonFormField<SatuanObat>(
                  key: ValueKey<String>(_selectedSatuan.id),
                  initialValue: _selectedSatuan,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Satuan'),
                  items: _satuanList
                      .map(
                        (s) => DropdownMenuItem<SatuanObat>(
                          value: s,
                          child: Text(
                            '${s.namaSatuan} (${s.faktorKeDasar} ${_obat.satuanDasar})',
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _selectedSatuan = val);
                      _refreshPreview();
                    }
                  },
                ),
                TextFormField(
                  controller: _qtyController,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => _schedulePreviewRefresh(),
                  decoration: const InputDecoration(labelText: 'Jumlah *'),
                  validator: (val) {
                    final n = int.tryParse((val ?? '').trim());
                    return (n == null || n <= 0) ? 'Harus > 0' : null;
                  },
                ),
              ),
              if (qtyDasar != null) ...<Widget>[
                const SizedBox(height: 8),
                InfoBannerBox(
                  text:
                      'Total permintaan dalam satuan dasar: $qtyDasar ${_obat.satuanDasar}.',
                ),
              ],
              const SizedBox(height: 16),
              const Text(
                'Pratinjau Alokasi Batch (FEFO)',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.brandBlue,
                ),
              ),
              const SizedBox(height: 8),
              _buildPreviewSection(),
              const SizedBox(height: 16),
              TextFormField(
                controller: _noDokumenController,
                decoration: const InputDecoration(
                  labelText: 'No. Dokumen / Referensi (Opsional)',
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _tujuanController,
                decoration: const InputDecoration(
                  labelText: 'Tujuan / Keterangan (Opsional)',
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _catatanController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Catatan (Opsional)',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPreviewSection() {
    if (_loadingPreview || _previewPending) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          LinearProgressIndicator(semanticsLabel: 'Memuat alokasi FEFO'),
          SizedBox(height: 8),
          Text('Memuat alokasi batch...'),
        ],
      );
    }

    if (_previewError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          InfoBannerBox(
            text: _previewError!,
            isWarning: true,
            icon: Icons.error_outline,
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _refreshPreview,
            icon: const Icon(Icons.refresh),
            label: const Text('Muat Ulang Alokasi'),
          ),
        ],
      );
    }

    final preview = _preview;
    if (preview == null) {
      return const InfoBannerBox(
        text: 'Masukkan jumlah keluar untuk melihat pratinjau alokasi batch.',
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (preview.blockedExpiredBatches.isNotEmpty) ...<Widget>[
          InfoBannerBox(
            isWarning: true,
            icon: Icons.block,
            text:
                '${preview.blockedExpiredBatches.length} batch ED/hari-H otomatis diblokir dari alokasi jual.',
          ),
          const SizedBox(height: 8),
        ],
        if (!preview.cukup)
          InfoBannerBox(
            isWarning: true,
            icon: Icons.warning_amber_rounded,
            text:
                'Stok layak jual tidak cukup. Tersedia ${preview.totalTersediaLayakJual} ${_obat.satuanDasar}, kurang ${preview.kekurangan} ${_obat.satuanDasar}.',
          ),
        if (preview.items.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          ...preview.items.map((item) {
            final batch = item.batchSummary.batch;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'Batch ${batch.nomorBatch}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'ED ${formatTanggalId(batch.tanggalEd)} | Sisa setelah ambil: ${item.saldoSesudah} ${_obat.satuanDasar}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      StatusPill(
                        text: '-${item.qtyDasarDiambil} ${_obat.satuanDasar}',
                        color: AppTheme.brandBlue,
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ],
    );
  }
}
