import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/obat_repository.dart';
import '../../../data/repositories/pembelian_repository.dart';
import '../../../data/repositories/pengaturan_repository.dart';
import '../../../data/repositories/supplier_repository.dart';
import '../../../data/repositories/sync_repository.dart';
import '../../../domain/enums/farmasi_enums.dart';
import '../../../domain/enums/sync_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/obat.dart';
import '../../../domain/models/supplier.dart';
import '../../../domain/models/surat_pesanan.dart';
import '../../../domain/utils/pembelian_rules.dart';
import '../../../domain/utils/tanggal_ed_parser.dart';
import '../../../domain/utils/terbilang.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';

class SuratPesananFormScreen extends StatefulWidget {
  const SuratPesananFormScreen({
    super.key,
    required this.pembelianRepository,
    required this.supplierRepository,
    required this.obatRepository,
    required this.pengaturanRepository,
    this.syncRepository,
    this.existing,
    this.clock,
  });

  final PembelianRepository pembelianRepository;
  final SupplierRepository supplierRepository;
  final ObatRepository obatRepository;
  final PengaturanRepository pengaturanRepository;
  final SyncRepository? syncRepository;
  final SuratPesananDetail? existing;
  final DateTime Function()? clock;

  @override
  State<SuratPesananFormScreen> createState() => _SuratPesananFormScreenState();
}

class _SuratPesananFormScreenState extends State<SuratPesananFormScreen> {
  final _scrollController = ScrollController();
  final _nomorSpCtrl = TextEditingController();
  final _tanggalSpCtrl = TextEditingController();
  final _apotekerCtrl = TextEditingController();
  final _sipaCtrl = TextEditingController();
  final _catatanCtrl = TextEditingController();

  late JenisSp _jenisSp;
  Supplier? _selectedSupplier;
  List<Supplier> _suppliers = <Supplier>[];
  List<ObatSummary> _obatSummaries = <ObatSummary>[];
  final List<_SpLineDraft> _lines = <_SpLineDraft>[];

  bool _loading = true;
  bool _saving = false;
  bool _savedAnyDraft = false;
  bool _companionLocked = false;
  String? _error;
  String? _draftId;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _draftId = e?.suratPesanan.id;
    _jenisSp = e?.suratPesanan.jenisSp ?? JenisSp.reguler;
    _nomorSpCtrl.text = e?.suratPesanan.nomorSp ?? '';
    _tanggalSpCtrl.text = e?.suratPesanan.tanggalSp ?? formatIsoDate(_now());
    _apotekerCtrl.text = e?.suratPesanan.namaApoteker ?? '';
    _sipaCtrl.text = e?.suratPesanan.nomorSipa ?? '';
    _catatanCtrl.text = e?.suratPesanan.catatan ?? '';
    _selectedSupplier = e?.supplier;
    _initData();
  }

  Future<void> _initData() async {
    try {
      final suppliers = await widget.supplierRepository.listSuppliers();
      final obats = await widget.obatRepository.listObatSummaries(
        hariIni: _now(),
      );
      final pengaturan = await widget.pengaturanRepository.getPengaturan();
      var companionLocked = false;
      final syncRepo = widget.syncRepository;
      if (syncRepo != null) {
        final syncState = await syncRepo.getSyncState();
        companionLocked = syncState.deviceRole == DeviceRole.pendamping &&
            syncState.batasiTerkendaliUtama;
      }

      if (widget.existing == null) {
        final nextNo = await widget.pembelianRepository.generateNextNomorSp(
          _jenisSp,
          tanggal: _now(),
        );
        if (_nomorSpCtrl.text.trim().isEmpty) {
          _nomorSpCtrl.text = nextNo;
        }
        if (_apotekerCtrl.text.trim().isEmpty) {
          _apotekerCtrl.text = pengaturan.namaApoteker ?? '';
        }
        if (_sipaCtrl.text.trim().isEmpty) {
          _sipaCtrl.text = pengaturan.nomorSipa ?? '';
        }
      } else {
        for (final item in widget.existing!.items) {
          final withSatuan = await widget.obatRepository.getObatWithSatuan(
            item.obatId,
          );
          if (withSatuan != null) {
            final satuan = withSatuan.satuanList.cast<SatuanObat?>().firstWhere(
                  (s) => s!.id == item.satuanId,
                  orElse: () => withSatuan.satuanList.first,
                )!;
            _lines.add(
              _SpLineDraft(
                obat: withSatuan.obat,
                satuan: satuan,
                qtyPesanInput: item.qtyPesanInput,
                catatan: item.catatan,
              ),
            );
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _suppliers = suppliers;
        _obatSummaries = obats.items;
        _companionLocked = companionLocked;
        if (_selectedSupplier == null && suppliers.isNotEmpty) {
          _selectedSupplier = suppliers.first;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat data awal SP: $e';
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _nomorSpCtrl.dispose();
    _tanggalSpCtrl.dispose();
    _apotekerCtrl.dispose();
    _sipaCtrl.dispose();
    _catatanCtrl.dispose();
    super.dispose();
  }

  Future<void> _onChangeJenisSp(JenisSp next) async {
    setState(() {
      _jenisSp = next;
      _lines.removeWhere((l) => l.obat.jenisSp != next);
      if (next == JenisSp.narkotika && _lines.length > 1) {
        _lines.removeRange(1, _lines.length);
      }
    });
    if (_draftId == null) {
      final generated = await widget.pembelianRepository.generateNextNomorSp(
        next,
        tanggal: _now(),
      );
      if (mounted) {
        setState(() => _nomorSpCtrl.text = generated);
      }
    }
  }

  Future<void> _pickTanggal() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() => _tanggalSpCtrl.text = formatIsoDate(picked));
  }

  Future<void> _tambahItemDialog() async {
    if (_jenisSp == JenisSp.narkotika && _lines.isNotEmpty) {
      setState(() {
        _error =
            'SP Narkotika hanya boleh berisi tepat 1 baris item obat sesuai Permenkes 5/2023.';
      });
      return;
    }
    if (_selectedSupplier == null) {
      setState(() => _error = 'Pilih supplier terlebih dahulu.');
      return;
    }

    final matchingObats = _obatSummaries
        .where((s) => s.obat.jenisSp == _jenisSp)
        .map((s) => s.obat)
        .toList();
    if (matchingObats.isEmpty) {
      setState(() {
        _error =
            'Tidak ada obat aktif dengan jenis SP ${_jenisSp.label} di master obat.';
      });
      return;
    }

    Obat selectedObat = matchingObats.first;
    var obatDetail = await widget.obatRepository.getObatWithSatuan(
      selectedObat.id,
    );
    if (!mounted || obatDetail == null) return;
    List<SatuanObat> satuanList = obatDetail.satuanList;
    SatuanObat selectedSatuan = satuanList.firstWhere(
      (s) => s.isSatuanBeliDefault,
      orElse: () => satuanList.first,
    );
    final qtyCtrl = TextEditingController(text: '1');
    final noteCtrl = TextEditingController();
    String? dialogError;

    final added = await showDialog<_SpLineDraft>(
      context: context,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          qtyCtrl.dispose();
          noteCtrl.dispose();
        },
        child: StatefulBuilder(
          builder: (ctx, setDlgState) {
          final qtyParsed = int.tryParse(qtyCtrl.text.trim()) ?? 0;
          return AlertDialog(
            title: const Text('Tambah Item Surat Pesanan'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (dialogError != null) ...<Widget>[
                    InfoBannerBox(isWarning: true, text: dialogError!),
                    const SizedBox(height: 8),
                  ],
                  DropdownButtonFormField<String>(
                    key: ValueKey<String>(selectedObat.id),
                    initialValue: selectedObat.id,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Pilih Obat *'),
                    items: matchingObats
                        .map(
                          (o) => DropdownMenuItem<String>(
                            value: o.id,
                            child: Text(
                              '${o.namaObat}${o.kekuatan != null ? ' ${o.kekuatan}' : ''}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (id) async {
                      if (id == null) return;
                      final next = await widget.obatRepository
                          .getObatWithSatuan(id);
                      if (next == null || !ctx.mounted) return;
                      setDlgState(() {
                        selectedObat = next.obat;
                        satuanList = next.satuanList;
                        selectedSatuan = satuanList.firstWhere(
                          (s) => s.isSatuanBeliDefault,
                          orElse: () => satuanList.first,
                        );
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    key: ValueKey<String>(
                      '${selectedObat.id}_${selectedSatuan.id}',
                    ),
                    initialValue: selectedSatuan.id,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Satuan *'),
                    items: satuanList
                        .map(
                          (s) => DropdownMenuItem<String>(
                            value: s.id,
                            child: Text(
                              '${s.namaSatuan} (x${s.faktorKeDasar})',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (sid) {
                      if (sid == null) return;
                      setDlgState(() {
                        selectedSatuan =
                            satuanList.firstWhere((s) => s.id == sid);
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: qtyCtrl,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setDlgState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Jumlah Pesan *',
                    ),
                  ),
                  if (_jenisSp == JenisSp.narkotika && qtyParsed > 0) ...<Widget>[
                    const SizedBox(height: 6),
                    Text(
                      'Terbilang: $qtyParsed (${terbilangIndonesia(qtyParsed)}) ${selectedSatuan.namaSatuan}',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.brandBlue,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Catatan Item (Opsional)',
                    ),
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Batal'),
              ),
              ElevatedButton(
                onPressed: () {
                  if (_lines.any((l) => l.obat.id == selectedObat.id)) {
                    setDlgState(
                      () => dialogError =
                          'Obat "${selectedObat.namaObat}" sudah ada di daftar SP. Hapus baris lama jika ingin mengubah jumlah.',
                    );
                    return;
                  }
                  final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
                  if (qty <= 0) {
                    setDlgState(() => dialogError = 'Jumlah pesan harus > 0.');
                    return;
                  }
                  try {
                    validateSupplierUntukObat(
                      supplier: _selectedSupplier!,
                      obat: selectedObat,
                    );
                  } on DomainValidationException catch (e) {
                    setDlgState(() => dialogError = e.message);
                    return;
                  }
                  Navigator.of(ctx).pop(
                    _SpLineDraft(
                      obat: selectedObat,
                      satuan: selectedSatuan,
                      qtyPesanInput: qty,
                      catatan: noteCtrl.text.trim(),
                    ),
                  );
                },
                child: const Text('Tambahkan'),
              ),
              ],
            );
          },
        ),
      ),
    );

    if (added != null && mounted) {
      setState(() {
        _error = null;
        _lines.add(added);
      });
    }
  }

  Future<void> _submit({required bool kirimLangsung}) async {
    if (_saving) return;
    if (_selectedSupplier == null) {
      setState(() => _error = 'Pilih supplier terlebih dahulu.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final saved = await widget.pembelianRepository.saveDraftSuratPesanan(
        id: _draftId,
        nomorSp: _nomorSpCtrl.text,
        jenisSp: _jenisSp,
        supplierId: _selectedSupplier!.id,
        tanggalSpInput: _tanggalSpCtrl.text,
        namaApoteker: _apotekerCtrl.text,
        nomorSipa: _sipaCtrl.text,
        catatan: _catatanCtrl.text,
        items: _lines
            .map(
              (l) => SuratPesananItemInput(
                obat: l.obat,
                satuan: l.satuan,
                qtyPesanInput: l.qtyPesanInput,
                catatan: l.catatan,
              ),
            )
            .toList(),
      );
      _draftId = saved.suratPesanan.id;
      _savedAnyDraft = true;
      if (kirimLangsung) {
        await widget.pembelianRepository.kirimSuratPesanan(
          saved.suratPesanan.id,
          namaApoteker: _apotekerCtrl.text,
          nomorSipa: _sipaCtrl.text,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _saving = false;
      });
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal menyimpan Surat Pesanan: $e';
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
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = _draftId != null;
    final wajibApj = _jenisSp != JenisSp.reguler;

    final supplierOptions = <Supplier>[
      ..._suppliers,
      if (_selectedSupplier != null &&
          !_suppliers.any((s) => s.id == _selectedSupplier!.id))
        _selectedSupplier!,
    ];

    return PopScope<bool>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || _saving) return;
        Navigator.of(context).pop(_savedAnyDraft);
      },
      child: Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: Text(isEdit ? 'Ubah Draft SP' : 'Buat Surat Pesanan'),
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: _saving
              ? null
              : () => Navigator.of(context).pop(_savedAnyDraft),
        ),
      ),
      bottomNavigationBar: _loading
          ? null
          : Container(
              padding: EdgeInsets.fromLTRB(
                16, 8, 16, 8 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
              ),
              child: SafeArea(
                top: false,
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton(
                        onPressed:
                            _saving ? null : () => _submit(kirimLangsung: false),
                        child: const Text('Simpan Draft'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.submitTeal,
                        ),
                        onPressed: (_saving ||
                                (_companionLocked &&
                                    _jenisSp != JenisSp.reguler))
                            ? null
                            : () => _submit(kirimLangsung: true),
                        child: const Text('Simpan & Kirim SP'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: <Widget>[
                if (_companionLocked && _jenisSp != JenisSp.reguler) ...<Widget>[
                  const InfoBannerBox(
                    key: ValueKey<String>('sp_form_companion_lock_banner'),
                    isWarning: true,
                    icon: Icons.lock_outline,
                    text:
                        'Kunci Perangkat Pendamping aktif: penerbitan/pengiriman SP Terkendali (Narkotika, Psikotropika, Prekursor, OOT) diblokir di perangkat ini. Buat dan kirim di Perangkat Utama atau minta APJ membuka kunci sementara di menu Sinkronisasi.',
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
                DropdownButtonFormField<JenisSp>(
                  key: ValueKey<JenisSp>(_jenisSp),
                  initialValue: _jenisSp,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Jenis Surat Pesanan *',
                  ),
                  items: JenisSp.values
                      .map(
                        (j) => DropdownMenuItem<JenisSp>(
                          value: j,
                          child: Text(j.label),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) _onChangeJenisSp(v);
                  },
                ),
                if (_jenisSp == JenisSp.narkotika) ...<Widget>[
                  const SizedBox(height: 8),
                  const InfoBannerBox(
                    isWarning: true,
                    icon: Icons.gpp_maybe_outlined,
                    text:
                        'SP Narkotika (Permenkes 5/2023): wajib tepat 1 item obat, ditujukan ke PBF Izin Khusus Narkotika, dan mencantumkan angka & terbilang huruf.',
                  ),
                ],
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey<String?>(_selectedSupplier?.id),
                  initialValue: _selectedSupplier?.id,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Supplier *'),
                  items: supplierOptions
                      .map(
                        (s) => DropdownMenuItem<String>(
                          value: s.id,
                          child: Text(
                            '${s.namaSupplier} (${s.jenisPemasok.shortLabel})${s.isAktif ? '' : ' [Diarsipkan]'}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (id) {
                    if (id == null) return;
                    setState(() {
                      _selectedSupplier =
                          supplierOptions.firstWhere((s) => s.id == id);
                    });
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _nomorSpCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nomor SP *',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _tanggalSpCtrl,
                        decoration: InputDecoration(
                          labelText: 'Tanggal SP *',
                          suffixIcon: IconButton(
                            tooltip: 'Pilih tanggal SP',
                            onPressed: _pickTanggal,
                            icon: const Icon(Icons.calendar_today_outlined),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _apotekerCtrl,
                        decoration: InputDecoration(
                          labelText: wajibApj
                              ? 'Nama Apoteker *'
                              : 'Nama Apoteker',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _sipaCtrl,
                        decoration: InputDecoration(
                          labelText: wajibApj ? 'Nomor SIPA *' : 'Nomor SIPA',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _catatanCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Catatan SP (Opsional)',
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    const Expanded(
                      child: Text(
                        'Daftar Item SP',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.brandBlue,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: (_jenisSp == JenisSp.narkotika &&
                              _lines.isNotEmpty)
                          ? null
                          : _tambahItemDialog,
                      icon: const Icon(Icons.add),
                      label: const Text('Tambah Item'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_lines.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'Belum ada item di Surat Pesanan ini.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    ),
                  )
                else
                  ...List<Widget>.generate(_lines.length, (idx) {
                    final line = _lines[idx];
                    final qtyDasar =
                        line.qtyPesanInput * line.satuan.faktorKeDasar;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        child: ListTile(
                          title: Text(
                            line.obat.namaObat,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${line.qtyPesanInput} ${line.satuan.namaSatuan} ($qtyDasar ${line.obat.satuanDasar})'
                            '${_jenisSp == JenisSp.narkotika ? '\nTerbilang: ${line.qtyPesanInput} (${terbilangIndonesia(line.qtyPesanInput)}) ${line.satuan.namaSatuan}' : ''}',
                          ),
                          trailing: IconButton(
                            tooltip: 'Hapus item',
                            onPressed: () =>
                                setState(() => _lines.removeAt(idx)),
                            icon: const Icon(
                              Icons.delete_outline,
                              color: AppTheme.dangerRed,
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
              ],
            ),
      ),
    );
  }
}

class _SpLineDraft {
  const _SpLineDraft({
    required this.obat,
    required this.satuan,
    required this.qtyPesanInput,
    this.catatan,
  });

  final Obat obat;
  final SatuanObat satuan;
  final int qtyPesanInput;
  final String? catatan;
}
