import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/obat_repository.dart';
import '../../../data/repositories/stok_opname_repository.dart';
import '../../../data/repositories/sync_repository.dart';
import '../../../domain/enums/opname_enums.dart';
import '../../../domain/enums/sync_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/obat.dart';
import '../../../domain/models/stok_opname.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../domain/utils/tanggal_ed_parser.dart';
import '../../../services/document_printer_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';
import 'stok_opname_detail_screen.dart';

class StokOpnameFormScreen extends StatefulWidget {
  const StokOpnameFormScreen({
    super.key,
    required this.stokOpnameId,
    required this.stokOpnameRepository,
    required this.obatRepository,
    this.syncRepository,
    this.documentPrinterService,
    this.clock,
  });

  final String stokOpnameId;
  final StokOpnameRepository stokOpnameRepository;
  final ObatRepository obatRepository;
  final SyncRepository? syncRepository;
  final DocumentPrinterService? documentPrinterService;
  final DateTime Function()? clock;

  @override
  State<StokOpnameFormScreen> createState() => _StokOpnameFormScreenState();
}

class _StokOpnameFormScreenState extends State<StokOpnameFormScreen> {
  final _scrollController = ScrollController();
  final _searchCtrl = TextEditingController();
  final _apotekerCtrl = TextEditingController();
  final _sipaCtrl = TextEditingController();
  final _catatanBaCtrl = TextEditingController();

  final Map<String, TextEditingController> _layakCtrls =
      <String, TextEditingController>{};
  final Map<String, TextEditingController> _rusakCtrls =
      <String, TextEditingController>{};
  final Map<String, TextEditingController> _alasanCtrls =
      <String, TextEditingController>{};
  final Map<String, TextEditingController> _investigasiCtrls =
      <String, TextEditingController>{};

  bool _loading = true;
  bool _saving = false;
  bool _companionLocked = false;
  bool _showAllInvestigationFields = false;
  String? _error;
  StokOpnameDetail? _detail;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchCtrl.dispose();
    _apotekerCtrl.dispose();
    _sipaCtrl.dispose();
    _catatanBaCtrl.dispose();
    _clearItemControllers();
    super.dispose();
  }

  void _clearItemControllers() {
    for (final c in _layakCtrls.values) {
      c.dispose();
    }
    for (final c in _rusakCtrls.values) {
      c.dispose();
    }
    for (final c in _alasanCtrls.values) {
      c.dispose();
    }
    for (final c in _investigasiCtrls.values) {
      c.dispose();
    }
    _layakCtrls.clear();
    _rusakCtrls.clear();
    _alasanCtrls.clear();
    _investigasiCtrls.clear();
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await widget.stokOpnameRepository.getStokOpnameDetail(
        widget.stokOpnameId,
      );
      var companionLocked = false;
      final syncRepo = widget.syncRepository;
      if (syncRepo != null) {
        final syncState = await syncRepo.getSyncState();
        companionLocked = syncState.deviceRole == DeviceRole.pendamping &&
            syncState.batasiTerkendaliUtama;
      }
      if (!mounted) return;
      _clearItemControllers();
      if (d != null) {
        _apotekerCtrl.text = d.opname.namaApoteker ?? '';
        _sipaCtrl.text = d.opname.nomorSipa ?? '';
        _catatanBaCtrl.text = d.opname.catatanBeritaAcara ?? '';
        for (final item in d.items) {
          _layakCtrls[item.id] =
              TextEditingController(text: '${item.qtyFisikLayak}');
          _rusakCtrls[item.id] =
              TextEditingController(text: '${item.qtyFisikRusakEd}');
          _alasanCtrls[item.id] =
              TextEditingController(text: item.alasanSelisih ?? '');
          _investigasiCtrls[item.id] =
              TextEditingController(text: item.hasilInvestigasi ?? '');
        }
      }
      setState(() {
        _detail = d;
        _companionLocked = companionLocked;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat sesi Stok Opname: $e';
        _loading = false;
      });
    }
  }

  Future<void> _flushAllDraftEdits({String? excludeItemId}) async {
    final d = _detail;
    if (d == null) return;
    await widget.stokOpnameRepository.updateHeaderDraft(
      stokOpnameId: d.opname.id,
      namaApoteker: _apotekerCtrl.text,
      nomorSipa: _sipaCtrl.text,
      catatanBeritaAcara: _catatanBaCtrl.text,
    );
    for (final item in d.items) {
      if (excludeItemId != null && item.id == excludeItemId) continue;
      final layakRaw = (_layakCtrls[item.id]?.text ?? '0').trim();
      final rusakRaw = (_rusakCtrls[item.id]?.text ?? '0').trim();
      final layak = layakRaw.isEmpty ? 0 : (int.tryParse(layakRaw) ?? -1);
      final rusak = rusakRaw.isEmpty ? 0 : (int.tryParse(rusakRaw) ?? -1);
      if (layak < 0 || rusak < 0) {
        throw DomainValidationException(
          'Qty fisik pada "${item.namaObatSnapshot}" batch ${item.nomorBatchSnapshot} wajib bilangan bulat >= 0.',
        );
      }
      await widget.stokOpnameRepository.updateItemHitung(
        stokOpnameId: d.opname.id,
        itemId: item.id,
        qtyFisikLayak: item.isCekKarantina ? 0 : layak,
        qtyFisikRusakEd: rusak,
        alasanSelisih: _alasanCtrls[item.id]?.text,
        hasilInvestigasi: _investigasiCtrls[item.id]?.text,
      );
    }
  }

  Future<void> _simpanDraft() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _flushAllDraftEdits();
      if (!mounted) return;
      await _loadData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Draft Stok Opname tersimpan.')),
      );
    } on DomainValidationException catch (e) {
      _onFail(e.message);
    } catch (e) {
      _onFail('Gagal menyimpan draft: $e');
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _hapusBatchTemuan(StokOpnameItem item) async {
    final d = _detail;
    if (_saving || d == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _flushAllDraftEdits(excludeItemId: item.id);
      await widget.stokOpnameRepository.hapusItemTemuan(
        stokOpnameId: d.opname.id,
        itemId: item.id,
      );
      if (!mounted) return;
      await _loadData();
    } on DomainValidationException catch (e) {
      _onFail(e.message);
    } catch (e) {
      _onFail('Gagal menghapus batch temuan: $e');
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _openTambahBatchTemuan() async {
    final d = _detail;
    if (_saving || d == null) return;
    final obatsRes = await widget.obatRepository.listObatSummaries(
      hariIni: _now(),
    );
    if (!mounted) return;
    final obats = obatsRes.items.map((e) => e.obat).toList();
    if (obats.isEmpty) {
      _onFail('Belum ada obat aktif di Master Obat.');
      return;
    }

    Obat selectedObat = obats.first;
    final batchCtrl = TextEditingController();
    final edCtrl = TextEditingController();
    final layakCtrl = TextEditingController(text: '0');
    final rusakCtrl = TextEditingController(text: '0');
    final hppCtrl =
        TextEditingController(text: '${selectedObat.hargaBeliReferensi}');
    final alasanCtrl = TextEditingController();
    final investigasiCtrl = TextEditingController();
    String? dlgErr;
    var isSubmitting = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          batchCtrl.dispose();
          edCtrl.dispose();
          layakCtrl.dispose();
          rusakCtrl.dispose();
          hppCtrl.dispose();
          alasanCtrl.dispose();
          investigasiCtrl.dispose();
        },
        child: StatefulBuilder(
          builder: (ctx, setDlgState) => PopScope<Object?>(
            canPop: !isSubmitting,
            child: AlertDialog(
            title: const Text('Tambah Batch Temuan SO'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (dlgErr != null) ...<Widget>[
                    InfoBannerBox(isWarning: true, text: dlgErr!),
                    const SizedBox(height: 8),
                  ],
                  DropdownButtonFormField<String>(
                    key: ValueKey<String>(selectedObat.id),
                    initialValue: selectedObat.id,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Obat *'),
                    items: obats
                        .map(
                          (o) => DropdownMenuItem<String>(
                            value: o.id,
                            child: Text(
                              o.namaObat,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: isSubmitting
                        ? null
                        : (id) {
                            if (id == null) return;
                            setDlgState(() {
                              selectedObat =
                                  obats.firstWhere((o) => o.id == id);
                              hppCtrl.text =
                                  '${selectedObat.hargaBeliReferensi}';
                            });
                          },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: batchCtrl,
                    enabled: !isSubmitting,
                    decoration: const InputDecoration(labelText: 'Nomor Batch *'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: edCtrl,
                    enabled: !isSubmitting,
                    decoration: const InputDecoration(
                      labelText: 'Tanggal ED (MM/YYYY / ISO) *',
                      hintText: '12/2028',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: layakCtrl,
                          enabled: !isSubmitting,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Qty Layak (${selectedObat.satuanDasar})',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: rusakCtrl,
                          enabled: !isSubmitting,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Qty Rusak/ED',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: hppCtrl,
                    enabled: !isSubmitting,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'HPP Satuan Dasar (Rp)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: alasanCtrl,
                    enabled: !isSubmitting,
                    decoration: const InputDecoration(
                      labelText: 'Alasan Temuan Batch *',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: investigasiCtrl,
                    enabled: !isSubmitting,
                    decoration: const InputDecoration(
                      labelText: 'Hasil Investigasi',
                    ),
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed:
                    isSubmitting ? null : () => Navigator.of(ctx).pop(false),
                child: const Text('Batal'),
              ),
              ElevatedButton(
                onPressed: isSubmitting
                    ? null
                    : () async {
                        final rawLayak = layakCtrl.text.trim();
                        final rawRusak = rusakCtrl.text.trim();
                        final rawHpp = hppCtrl.text;
                        final rawBatch = batchCtrl.text;
                        final rawEd = edCtrl.text;
                        final rawAlasan = alasanCtrl.text;
                        final rawInvestigasi = investigasiCtrl.text;
                        final chosenObatId = selectedObat.id;
                        setDlgState(() {
                          isSubmitting = true;
                          dlgErr = null;
                        });
                        try {
                          await _flushAllDraftEdits();
                          final qLayak = rawLayak.isEmpty
                              ? 0
                              : (int.tryParse(rawLayak) ?? -1);
                          final qRusak = rawRusak.isEmpty
                              ? 0
                              : (int.tryParse(rawRusak) ?? -1);
                          final hpp = parseRupiahInput(
                            rawHpp,
                            fieldName: 'HPP',
                          );
                          await widget.stokOpnameRepository.tambahBatchTemuan(
                            stokOpnameId: d.opname.id,
                            obatId: chosenObatId,
                            nomorBatch: rawBatch,
                            tanggalEdInput: rawEd,
                            qtyFisikLayak: qLayak,
                            qtyFisikRusakEd: qRusak,
                            hppSatuanDasar: hpp,
                            alasanSelisih: rawAlasan,
                            hasilInvestigasi: rawInvestigasi,
                          );
                          if (ctx.mounted) Navigator.of(ctx).pop(true);
                        } on DomainValidationException catch (e) {
                          if (ctx.mounted) {
                            setDlgState(() {
                              dlgErr = e.message;
                              isSubmitting = false;
                            });
                          }
                        } on BatchStatusException catch (e) {
                          if (ctx.mounted) {
                            setDlgState(() {
                              dlgErr = e.message;
                              isSubmitting = false;
                            });
                          }
                        } catch (e) {
                          if (ctx.mounted) {
                            setDlgState(() {
                              dlgErr = 'Gagal menambah batch temuan: $e';
                              isSubmitting = false;
                            });
                          }
                        }
                      },
                child: Text(isSubmitting ? 'Menyimpan...' : 'Tambahkan'),
              ),
            ],
            ),
          ),
        ),
      ),
    );

    if (saved == true && mounted) {
      await _loadData();
    }
  }

  Future<void> _finalisasi() async {
    final d = _detail;
    if (_saving || d == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Finalisasi Berita Acara Stok Opname?'),
        content: Text(
          'Berita Acara "${d.opname.nomorBa}" akan dikunci permanen dan seluruh penyesuaian selisih serta pemindahan rusak/ED ke karantina akan dicatat ke buku mutasi stok. Lanjutkan?',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.submitTeal,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Ya, Finalisasi'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _saving) return;

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _flushAllDraftEdits();
      final finalized = await widget.stokOpnameRepository.finalisasiStokOpname(
        stokOpnameId: d.opname.id,
        namaApoteker: _apotekerCtrl.text,
        nomorSipa: _sipaCtrl.text,
        catatanBeritaAcara: _catatanBaCtrl.text,
      );
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => StokOpnameDetailScreen(
            stokOpnameId: finalized.opname.id,
            stokOpnameRepository: widget.stokOpnameRepository,
            documentPrinterService: widget.documentPrinterService,
          ),
        ),
      );
    } on DomainValidationException catch (e) {
      if (mounted) {
        setState(() => _showAllInvestigationFields = true);
      }
      _onFail(e.message);
    } on InsufficientStockException catch (e) {
      if (mounted) {
        setState(() => _showAllInvestigationFields = true);
      }
      _onFail(e.message);
    } on BatchStatusException catch (e) {
      _onFail(e.message);
    } catch (e) {
      _onFail('Gagal memfinalisasi Stok Opname: $e');
    }
  }

  Future<void> _batalkanDraft() async {
    final d = _detail;
    if (_saving || d == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Batalkan Draft Stok Opname?'),
        content: Text(
          'Draft "${d.opname.nomorBa}" akan dibatalkan dan tidak dapat diubah lagi. Lanjutkan?',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Tidak'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.dangerRed,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Ya, Batalkan Draft'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _saving) return;

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.stokOpnameRepository.batalkanDraftOpname(d.opname.id);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      _onFail(e.message);
    } catch (e) {
      _onFail('Gagal membatalkan draft opname: $e');
    }
  }

  void _onFail(String message) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _saving = false;
    });
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    final isKarantina = d?.opname.modeOpname == ModeOpname.cekKarantina;
    final query = _searchCtrl.text.trim().toLowerCase();
    final filteredItems = (d?.items ?? const <StokOpnameItem>[]).where((i) {
      if (query.isEmpty) return true;
      return i.namaObatSnapshot.toLowerCase().contains(query) ||
          i.nomorBatchSnapshot.toLowerCase().contains(query) ||
          (i.lokasiRakSnapshot ?? '').toLowerCase().contains(query);
    }).toList();

    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        backgroundColor: AppTheme.canvasBg,
        appBar: AppBar(
          title: Text(d?.opname.nomorBa ?? 'Draft Stok Opname'),
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: _saving ? null : () => Navigator.of(context).maybePop(),
          ),
          actions: <Widget>[
            if (d != null && d.opname.statusOpname == StatusOpname.draft)
              IconButton(
                tooltip: 'Batalkan Draft',
                onPressed: _saving ? null : _batalkanDraft,
                icon: const Icon(Icons.delete_sweep_outlined),
              ),
          ],
        ),
        bottomNavigationBar: _loading || d == null
            ? null
            : Container(
                padding: EdgeInsets.fromLTRB(
                  16, 10, 16, 16 + MediaQuery.viewInsetsOf(context).bottom,
                ),
                decoration: const BoxDecoration(
                  color: AppTheme.surfaceWhite,
                  border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
                ),
                child: SafeArea(
                  top: false,
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _saving ? null : _simpanDraft,
                          child: const Text('Simpan Draft'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.submitTeal,
                          ),
                          onPressed: (_saving || _companionLocked)
                              ? null
                              : _finalisasi,
                          child: const Text(
                            'Finalisasi Berita Acara',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : d == null
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          _error ?? 'Sesi Stok Opname tidak ditemukan.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton.icon(
                          onPressed: _loadData,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Coba Lagi'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                  children: <Widget>[
                    if (_companionLocked) ...<Widget>[
                      const InfoBannerBox(
                        key: ValueKey<String>('so_form_companion_lock_banner'),
                        isWarning: true,
                        icon: Icons.lock_outline,
                        text:
                            'Kunci Perangkat Pendamping aktif: finalisasi Stok Opname diblokir di perangkat ini. Pindahkan proses finalisasi ke Perangkat Utama atau minta APJ membuka kunci sementara di menu Sinkronisasi.',
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_error != null) ...<Widget>[
                      InfoBannerBox(
                        isWarning: true,
                        icon: Icons.error_outline,
                        text: _error!,
                      ),
                      const SizedBox(height: 12),
                    ],
                    InfoBannerBox(
                      text:
                          '${d.opname.cakupanLabel} | Mulai: ${formatTanggalId(d.opname.tanggalMulai)}\nFinalisasi menghitung ulang stok sistem real-time untuk mencegah selisih ganda bila ada penjualan di tengah sesi.',
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        hintText: 'Cari nama obat, nomor batch, atau rak',
                        prefixIcon: Icon(Icons.search),
                      ),
                    ),
                    if (!isKarantina) ...<Widget>[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: _saving ? null : _openTambahBatchTemuan,
                        icon: const Icon(Icons.add_box_outlined),
                        label: const Text('Tambah Batch Temuan'),
                      ),
                    ],
                    const SizedBox(height: 12),
                    ...filteredItems.map((item) {
                      final layakVal = int.tryParse(
                            (_layakCtrls[item.id]?.text ?? '0').trim(),
                          ) ??
                          0;
                      final rusakVal = int.tryParse(
                            (_rusakCtrls[item.id]?.text ?? '0').trim(),
                          ) ??
                          0;
                      final totalFisik =
                          item.isCekKarantina ? rusakVal : (layakVal + rusakVal);
                      final selisihPreview = totalFisik - item.stokSistemAwal;
                      final needsInvestigation = selisihPreview != 0 ||
                          (!item.isCekKarantina && rusakVal > 0) ||
                          item.isBatchTemuan ||
                          item.isTerkendali ||
                          _showAllInvestigationFields;

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Card(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: item.isTerkendali && needsInvestigation
                                  ? AppTheme.warningBorder
                                  : AppTheme.borderSubtle,
                              width: item.isTerkendali && needsInvestigation
                                  ? 1.5
                                  : 1,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Text(
                                        item.namaObatSnapshot,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    if (item.isTerkendali)
                                      const StatusPill(
                                        text: 'Terkendali',
                                        color: Color(0xFFB45309),
                                      ),
                                    if (item.isBatchTemuan) ...<Widget>[
                                      const SizedBox(width: 4),
                                      IconButton(
                                        tooltip: 'Hapus batch temuan',
                                        onPressed: _saving
                                            ? null
                                            : () => _hapusBatchTemuan(item),
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          size: 20,
                                          color: AppTheme.dangerRed,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                Text(
                                  'Batch ${item.nomorBatchSnapshot} | ED ${formatTanggalId(item.tanggalEdSnapshot)} | Sistem awal: ${item.stokSistemAwal} ${item.satuanDasarSnapshot}',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: <Widget>[
                                    if (!item.isCekKarantina) ...<Widget>[
                                      Expanded(
                                        child: TextField(
                                          controller: _layakCtrls[item.id],
                                          keyboardType: TextInputType.number,
                                          onChanged: (_) => setState(() {}),
                                          decoration: const InputDecoration(
                                            labelText: 'Fisik Layak',
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                    Expanded(
                                      child: TextField(
                                        controller: _rusakCtrls[item.id],
                                        keyboardType: TextInputType.number,
                                        onChanged: (_) => setState(() {}),
                                        decoration: InputDecoration(
                                          labelText: item.isCekKarantina
                                              ? 'Fisik Karantina'
                                              : 'Rusak / ED',
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Pratinjau selisih: ${selisihPreview >= 0 ? '+$selisihPreview' : selisihPreview} (${formatRupiah(selisihPreview * item.hppSatuanDasar)})',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: selisihPreview == 0
                                        ? AppTheme.textSecondary
                                        : (selisihPreview < 0
                                            ? AppTheme.dangerRed
                                            : const Color(0xFF1B7F3A)),
                                  ),
                                ),
                                if (needsInvestigation) ...<Widget>[
                                  const SizedBox(height: 8),
                                  TextField(
                                    controller: _alasanCtrls[item.id],
                                    decoration: InputDecoration(
                                      labelText: item.isTerkendali
                                          ? 'Alasan Selisih / Kerusakan *'
                                          : 'Alasan Selisih / Kerusakan',
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  TextField(
                                    controller: _investigasiCtrls[item.id],
                                    decoration: InputDecoration(
                                      labelText: item.isTerkendali
                                          ? 'Hasil Investigasi *'
                                          : 'Hasil Investigasi (Opsional)',
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 12),
                    const Text(
                      'Otorisasi & Catatan Berita Acara',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.brandBlue,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextField(
                            controller: _apotekerCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Nama Apoteker (Wajib selisih NPP/OOT)',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _sipaCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Nomor SIPA',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _catatanBaCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Catatan Berita Acara (Opsional)',
                      ),
                    ),
                  ],
                ),
      ),
    );
  }
}
