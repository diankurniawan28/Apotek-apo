import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../data/repositories/obat_repository.dart';
import '../../data/repositories/rak_repository.dart';
import '../../domain/enums/farmasi_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/rak.dart';
import '../../domain/utils/pharmacy_barcode_parser.dart';
import '../../domain/utils/rupiah.dart';
import '../../services/barcode_scanner_service.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';
import '../widgets/segmented_toggle.dart';
import '../widgets/sticky_save_bar.dart';
import '../../data/repositories/ai_review.dart';
import '../../domain/utils/ai_farmasi_rules.dart';
import '../../services/gemini_foto_service.dart';
import 'ai/foto.dart';
import 'ai/faktur.dart';

class ObatFormScreen extends StatefulWidget {
  const ObatFormScreen({
    super.key,
    required this.obatRepository,
    this.rakRepository,
    this.existing,
    this.clock,
    this.barcodeScanner,
    this.invoiceRow,
  });

  final Fields? invoiceRow;

  final ObatRepository obatRepository;
  final RakRepository? rakRepository;
  final ObatWithSatuan? existing;
  final DateTime Function()? clock;
  final BarcodeScanLauncher? barcodeScanner;

  @override
  State<ObatFormScreen> createState() => _ObatFormScreenState();
}

class _SatuanFormRow {
  _SatuanFormRow({
    required this.id,
    required this.isSatuanDasar,
    required String nama,
    required int faktor,
    required int hargaJual,
    String? barcode,
    required this.isJualDefault,
    required this.isBeliDefault,
  })  : namaController = TextEditingController(text: nama),
        faktorController = TextEditingController(text: '$faktor'),
        hargaController = TextEditingController(text: '$hargaJual'),
        barcodeController = TextEditingController(text: barcode ?? '');

  final String id;
  final bool isSatuanDasar;
  final TextEditingController namaController;
  final TextEditingController faktorController;
  final TextEditingController hargaController;
  final TextEditingController barcodeController;
  bool isJualDefault;
  bool isBeliDefault;

  void dispose() {
    namaController.dispose();
    faktorController.dispose();
    hargaController.dispose();
    barcodeController.dispose();
  }
}

class _ObatFormScreenState extends State<ObatFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _scrollController = ScrollController();
  final _uuid = const Uuid();

  late final TextEditingController _skuController;
  late final TextEditingController _namaController;
  late final TextEditingController _zatAktifController;
  late final TextEditingController _kekuatanController;
  late final TextEditingController _hargaBeliRefController;
  late final TextEditingController _stokMinimalController;
  late final TextEditingController _batasOwaController;
  late final TextEditingController _batasReturHariController;
  late final TextEditingController _lokasiRakController;
  late final TextEditingController _kategoriTerapiController;
  late final TextEditingController _nieBpomController;
  late final TextEditingController _pabrikController;
  late final TextEditingController _indikasiController;
  late final TextEditingController _catatanController;

  late GolonganObat _golonganObat;
  late JenisSp _jenisSp;
  late bool _wajibResep;
  late bool _isOwa;
  late bool _isLasa;
  late bool _lemariKhususNpp;
  late KondisiSuhu _kondisiSuhu;
  late String _satuanDasar;
  String? _bentukSediaan;
  late StatusReturPbf _statusReturPbf;
  late bool _statusDijual;

  final List<_SatuanFormRow> _satuanRows = <_SatuanFormRow>[];
  final List<_SatuanFormRow> _removedSatuanRows = <_SatuanFormRow>[];
  Set<String> _lockedSatuanIds = <String>{};
  bool _isSaving = false;
  bool _loadingSku = false;
  bool _lockSatuanDasar = false;
  String? _formError;
  List<Rak> _rakList = const <Rak>[];
  String? _rakId;

  bool get _isEdit => widget.existing != null;
  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final o = existing?.obat;

    _skuController = TextEditingController(text: o?.kodeSku ?? '');
    _namaController = TextEditingController(text: o?.namaObat ?? '');
    _zatAktifController = TextEditingController(text: o?.zatAktif ?? '');
    _kekuatanController = TextEditingController(text: o?.kekuatan ?? '');
    _hargaBeliRefController = TextEditingController(
      text: '${o?.hargaBeliReferensi ?? 0}',
    );
    _stokMinimalController = TextEditingController(
      text: '${o?.stokMinimal ?? 0}',
    );
    _batasOwaController = TextEditingController(
      text: o?.batasMaksOwa != null ? '${o!.batasMaksOwa}' : '',
    );
    _batasReturHariController = TextEditingController(
      text: o?.batasReturEdHari != null ? '${o!.batasReturEdHari}' : '',
    );
    _lokasiRakController = TextEditingController(text: o?.lokasiRak ?? '');
    _rakId = o?.rakId;
    _kategoriTerapiController =
        TextEditingController(text: o?.kategoriTerapi ?? '');
    _nieBpomController = TextEditingController(text: o?.nieBpom ?? '');
    _pabrikController = TextEditingController(text: o?.pabrikPrinsipal ?? '');
    _indikasiController = TextEditingController(text: o?.indikasi ?? '');
    _catatanController = TextEditingController(text: o?.catatan ?? '');

    _golonganObat = o?.golonganObat ?? GolonganObat.bebas;
    _jenisSp = o?.jenisSp ?? _golonganObat.defaultJenisSp;
    _wajibResep = o?.wajibResep ?? _golonganObat.defaultWajibResep;
    _isOwa = o?.isOwa ?? false;
    _isLasa = o?.isLasa ?? false;
    _lemariKhususNpp = o?.lemariKhususNpp ?? _golonganObat.isNpp;
    _kondisiSuhu = o?.kondisiSuhu ?? KondisiSuhu.suhuRuang;
    _satuanDasar = o?.satuanDasar ?? kSatuanDasarStandar.first;
    _bentukSediaan = o?.bentukSediaan;
    _statusReturPbf = o?.statusReturPbf ?? StatusReturPbf.bebas;
    _statusDijual = o?.statusDijual ?? true;

    if (existing != null && existing.satuanList.isNotEmpty) {
      for (final s in existing.satuanList) {
        _satuanRows.add(
          _SatuanFormRow(
            id: s.id,
            isSatuanDasar: s.isSatuanDasar,
            nama: s.namaSatuan,
            faktor: s.faktorKeDasar,
            hargaJual: s.hargaJual,
            barcode: s.barcode,
            isJualDefault: s.isSatuanJualDefault,
            isBeliDefault: s.isSatuanBeliDefault,
          ),
        );
      }
    } else {
      _satuanRows.add(
        _SatuanFormRow(
          id: _uuid.v4(),
          isSatuanDasar: true,
          nama: _satuanDasar,
          faktor: 1,
          hargaJual: 0,
          isJualDefault: true,
          isBeliDefault: false,
        ),
      );
      _initSku();
    }
    if (_isEdit) {
      _loadSatuanDasarLock();
    }
    _loadRak();
    final row = widget.invoiceRow;
    if (row != null && !_isEdit) _applyPhoto(AiDraft(row, const [], captureId: _uuid.v4()));
  }

  AiDraft? _photo;
  void _applyPhoto(AiDraft draft) {
    _photo = draft;
    final f = draft.fields;
    _namaController.text = f['namaObat'] ?? '';
    _zatAktifController.text = f['zatAktif'] ?? '';
    _kekuatanController.text = f['kekuatan'] ?? '';
    _nieBpomController.text = f['nieBpom'] ?? '';
    _pabrikController.text = f['pabrikPrinsipal'] ?? '';
    _bentukSediaan = f['bentukSediaan'];
  }

  Future<void> _loadRak() async {
    final repo = widget.rakRepository;
    if (repo == null) return;
    try {
      final items = await repo.listRak();
      if (!mounted) return;
      setState(() => _rakList = items);
    } catch (_) {
      // Master rak opsional; form tetap bisa dipakai tanpa daftar rak.
    }
  }

  Future<void> _loadSatuanDasarLock() async {
    try {
      final obatId = widget.existing!.obat.id;
      final hasMutations =
          await widget.obatRepository.hasStockMutations(obatId);
      final referencedIds =
          await widget.obatRepository.listReferencedSatuanIds(obatId);
      if (!mounted) return;
      setState(() {
        _lockSatuanDasar = hasMutations;
        _lockedSatuanIds = referencedIds;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _lockSatuanDasar = true);
    }
  }

  Future<void> _initSku() async {
    setState(() => _loadingSku = true);
    try {
      final sku = await widget.obatRepository.generateNextSku();
      if (!mounted) return;
      if (_skuController.text.trim().isEmpty) {
        _skuController.text = sku;
      }
    } finally {
      if (mounted) setState(() => _loadingSku = false);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _skuController.dispose();
    _namaController.dispose();
    _zatAktifController.dispose();
    _kekuatanController.dispose();
    _hargaBeliRefController.dispose();
    _stokMinimalController.dispose();
    _batasOwaController.dispose();
    _batasReturHariController.dispose();
    _lokasiRakController.dispose();
    _kategoriTerapiController.dispose();
    _nieBpomController.dispose();
    _pabrikController.dispose();
    _indikasiController.dispose();
    _catatanController.dispose();
    for (final row in _satuanRows) {
      row.dispose();
    }
    for (final row in _removedSatuanRows) {
      row.dispose();
    }
    super.dispose();
  }

  void _onGolonganChanged(GolonganObat newGolongan) {
    setState(() {
      _golonganObat = newGolongan;
      if (newGolongan.isNpp) {
        _wajibResep = true;
        _lemariKhususNpp = true;
        _jenisSp = newGolongan.defaultJenisSp;
        _isOwa = false;
      } else {
        if (_jenisSp == JenisSp.narkotika || _jenisSp == JenisSp.psikotropika) {
          _jenisSp = JenisSp.reguler;
        }
        _lemariKhususNpp = false;
        _wajibResep = newGolongan.defaultWajibResep;
        if (newGolongan != GolonganObat.keras) {
          _isOwa = false;
        }
      }
    });
  }

  void _onSatuanDasarChanged(String newSatuan) {
    setState(() {
      _satuanDasar = newSatuan;
      for (final row in _satuanRows) {
        if (row.isSatuanDasar) {
          row.namaController.text = newSatuan;
          break;
        }
      }
    });
  }

  void _tambahSatuanBertingkat() {
    setState(() {
      _satuanRows.add(
        _SatuanFormRow(
          id: _uuid.v4(),
          isSatuanDasar: false,
          nama: 'Strip',
          faktor: 10,
          hargaJual: 0,
          isJualDefault: false,
          isBeliDefault: false,
        ),
      );
    });
  }

  void _hapusSatuan(_SatuanFormRow row) {
    if (row.isSatuanDasar) return;
    if (_lockedSatuanIds.contains(row.id)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Satuan ini sudah dipakai dalam transaksi/pembelian dan tidak dapat dihapus.',
          ),
        ),
      );
      return;
    }
    setState(() {
      _satuanRows.remove(row);
      // Tunda dispose controller sampai layar di-dispose agar tidak terjadi use-after-dispose pada frame animasi.
      _removedSatuanRows.add(row);
    });
  }

  void _setDefaultJual(_SatuanFormRow target) {
    setState(() {
      for (final r in _satuanRows) {
        r.isJualDefault = identical(r, target);
      }
    });
  }

  void _setDefaultBeli(_SatuanFormRow target) {
    setState(() {
      for (final r in _satuanRows) {
        r.isBeliDefault = identical(r, target);
      }
    });
  }

  void _scrollToTop() {
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _scanBarcodeForRow(_SatuanFormRow row) async {
    final launcher = widget.barcodeScanner ?? openDefaultBarcodeScanner;
    final raw = await launcher(context, title: 'Pindai Barcode Satuan');
    if (!mounted || raw == null || raw.trim().isEmpty) return;
    final parsed = parsePharmacyBarcode(raw);
    setState(() {
      if (parsed.isQrBpomWithNie) {
        _nieBpomController.text = parsed.nieBpom!;
      } else {
        final extracted = parsed.barcodeCandidates.isNotEmpty
            ? parsed.barcodeCandidates.first
            : parsed.raw;
        row.barcodeController.text = extracted;
      }
    });
    if (parsed.isQrBpomWithNie && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('NIE BPOM diisi dari QR.')),
      );
    }
  }

  Future<void> _simpan() async {
    if (_isSaving) return;
    setState(() => _formError = null);
    if (!_formKey.currentState!.validate()) {
      setState(() => _formError = 'Periksa kembali kolom yang bertanda merah.');
      _scrollToTop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Periksa isian form yang belum valid.'),
        ),
      );
      return;
    }

    try {
      final hargaBeliRef = parseRupiahInput(
        _hargaBeliRefController.text,
        fieldName: 'Harga beli referensi',
      );
      final rawStokMin = _stokMinimalController.text.trim();
      final stokMinimal =
          rawStokMin.isEmpty ? 0 : (int.tryParse(rawStokMin) ?? -1);
      if (stokMinimal < 0) {
        throw const DomainValidationException(
          'Stok minimal wajib bilangan bulat >= 0.',
        );
      }

      int? batasOwa;
      if (_isOwa) {
        final rawBatasOwa = _batasOwaController.text.trim();
        if (rawBatasOwa.isEmpty) {
          throw const DomainValidationException(
            'Batas maksimal OWA wajib diisi (> 0) untuk obat OWA.',
          );
        }
        batasOwa = int.tryParse(rawBatasOwa);
        if (batasOwa == null || batasOwa <= 0) {
          throw const DomainValidationException(
            'Batas maksimal OWA harus berupa angka > 0.',
          );
        }
      }

      int? batasReturHari;
      if (_statusReturPbf == StatusReturPbf.batasHari) {
        batasReturHari = int.tryParse(_batasReturHariController.text.trim());
        if (batasReturHari == null || batasReturHari <= 0) {
          throw const DomainValidationException(
            'Isi batas hari retur sebelum ED (> 0).',
          );
        }
      }

      final obatId = widget.existing?.obat.id ?? _uuid.v4();
      final nowIso = _now().toUtc().toIso8601String();
      final createdAt = widget.existing?.obat.createdAt ?? nowIso;

      final satuanList = <SatuanObat>[];
      var hargaJualDasar = 0;

      for (final row in _satuanRows) {
        final namaSatuan = row.isSatuanDasar
            ? _satuanDasar
            : row.namaController.text.trim();
        final faktor = row.isSatuanDasar
            ? 1
            : (int.tryParse(row.faktorController.text.trim()) ?? 0);
        final hargaSatuan = parseRupiahInput(
          row.hargaController.text,
          fieldName: 'Harga jual $namaSatuan',
        );
        if (row.isSatuanDasar) {
          hargaJualDasar = hargaSatuan;
        }
        satuanList.add(
          SatuanObat(
            id: row.id,
            obatId: obatId,
            namaSatuan: namaSatuan,
            faktorKeDasar: faktor,
            isSatuanDasar: row.isSatuanDasar,
            hargaJual: hargaSatuan,
            barcode: row.barcodeController.text.trim(),
            isSatuanJualDefault: row.isJualDefault,
            isSatuanBeliDefault: row.isBeliDefault,
          ),
        );
      }

      final obat = Obat(
        id: obatId,
        kodeSku: _skuController.text.trim(),
        namaObat: _namaController.text.trim(),
        zatAktif: _zatAktifController.text,
        bentukSediaan: _bentukSediaan,
        kekuatan: _kekuatanController.text,
        golonganObat: _golonganObat,
        jenisSp: _jenisSp,
        wajibResep: _wajibResep,
        isOwa: _isOwa,
        batasMaksOwa: batasOwa,
        isLasa: _isLasa,
        lemariKhususNpp: _lemariKhususNpp,
        kondisiSuhu: _kondisiSuhu,
        satuanDasar: _satuanDasar,
        hargaJualDasar: hargaJualDasar,
        hargaBeliReferensi: hargaBeliRef,
        stokMinimal: stokMinimal,
        leadTimeHari: widget.existing?.obat.leadTimeHari,
        safetyStock: widget.existing?.obat.safetyStock,
        statusReturPbf: _statusReturPbf,
        batasReturEdHari: batasReturHari,
        lokasiRak: _lokasiRakController.text,
        rakId: _rakId,
        kategoriTerapi: _kategoriTerapiController.text,
        nieBpom: _nieBpomController.text,
        pabrikPrinsipal: _pabrikController.text,
        indikasi: _indikasiController.text,
        catatan: _catatanController.text,
        statusDijual: _statusDijual,
        isAktif: widget.existing?.obat.isAktif ?? true,
        createdAt: createdAt,
        updatedAt: nowIso,
      );

      setState(() => _isSaving = true);
      AiReview? review;
      final photo = _photo;
      if (photo != null) {
        regularOnly(obat);
        if (satuanList.isEmpty) {
          throw const DomainValidationException('Obat wajib memiliki minimal satu satuan dasar.');
        }
        masterKey(obat, satuanList.first);
        final values = {
          'Nama': obat.namaObat, 'Zat aktif': obat.zatAktif ?? '', 'NIE (cek manual BPOM)': obat.nieBpom!,
          'Kekuatan': obat.kekuatan!, 'Bentuk': obat.bentukSediaan!, 'Pabrik': obat.pabrikPrinsipal ?? '',
          'Golongan': obat.golonganObat.label, 'Wajib resep': obat.wajibResep ? 'Ya' : 'Tidak',
          'Status terkendali / SP': obat.jenisSp.label, 'Suhu': obat.kondisiSuhu.name,
          'Harga beli': '${obat.hargaBeliReferensi}',
          for (final s in satuanList) 'Kemasan ${s.namaSatuan}': '${s.faktorKeDasar} ${obat.satuanDasar}, Rp${s.hargaJual}',
        };
        final access = await verifyDraft(context, widget.obatRepository.reviewers, values);
        if (!mounted) return;
        if (access == null) { setState(() => _isSaving = false); return; }
        review = AiReview(access, photo, values);
      }
      await widget.obatRepository.saveObat(
        obat: obat,
        satuanList: satuanList,
        photoSource: photo,
        review: review,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _formError = e.message;
        _isSaving = false;
      });
      _scrollToTop();
    } on DuplicateBarcodeException catch (e) {
      if (!mounted) return;
      setState(() {
        _formError = e.message;
        _isSaving = false;
      });
      _scrollToTop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _formError = 'Gagal menyimpan obat: $e';
        _isSaving = false;
      });
      _scrollToTop();
    }
  }

  bool get _rakTerkunciTerpilih {
    final id = _rakId;
    if (id == null) return false;
    for (final r in _rakList) {
      if (r.id == id) return r.isLemariTerkunci;
    }
    return false;
  }

  Widget _twoColOrStack(BuildContext context, Widget first, Widget second) {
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
    final showKerasOotWarning =
        _golonganObat == GolonganObat.keras &&
        _jenisSp == JenisSp.oot &&
        !_wajibResep;

    final spOptions = _golonganObat.isNpp
        ? <JenisSp>[_golonganObat.defaultJenisSp]
        : <JenisSp>[JenisSp.reguler, JenisSp.prekursor, JenisSp.oot];

    final bentukItems = <String>[
      ...kBentukSediaanStandar,
      if (_bentukSediaan != null &&
          !kBentukSediaanStandar.contains(_bentukSediaan))
        _bentukSediaan!,
    ];

    final satuanDasarItems = <String>[
      ...kSatuanDasarStandar,
      if (!kSatuanDasarStandar.contains(_satuanDasar)) _satuanDasar,
    ];

    return PopScope(
      canPop: !_isSaving,
      child: Scaffold(
        backgroundColor: AppTheme.canvasBg,
        appBar: AppBar(
          title: Text(_isEdit ? 'Edit Obat' : 'Tambah Obat'),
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
            label: 'Simpan',
            isSaving: _isSaving,
            onPressed: _simpan,
          ),
        ),
      body: Form(
        key: _formKey,
        child: ListView(
          controller: _scrollController,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
          children: <Widget>[
            if (!_isEdit && _photo == null)
              TextButton(onPressed: _isSaving ? null : () async {
                final draft = await Navigator.push<AiDraft>(context, MaterialPageRoute(builder: (_) => const FotoPage(AiDraftKind.produk)));
                if (mounted && draft != null) setState(() => _applyPhoto(draft));
              }, child: const Text('Isi dari foto kemasan')),
            if (_photo != null) InfoBannerBox(isWarning: true, text: '$draftLabel. Perlu cek manual NIE dan kemasan: ${_photo!.fields['kemasan'] ?? 'tidak terbaca'}. Pilih satuan dan golongan sesuai kemasan asli.'),
            // Pertahankan slot banner error tetap ada agar FormFieldState tidak terbuang saat error muncul/hilang.
            if (_formError != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: InfoBannerBox(
                  text: _formError!,
                  isWarning: true,
                  icon: Icons.error_outline,
                ),
              )
            else
              const SizedBox.shrink(),
            const _SectionHeading(title: 'Informasi Utama (Input Cepat)'),
            const SizedBox(height: 10),
            TextFormField(
              controller: _namaController,
              decoration: const InputDecoration(
                labelText: 'Nama Obat *',
                hintText: 'Misal: Paracetamol 500 mg',
              ),
              textInputAction: TextInputAction.next,
              validator: (val) =>
                  (val ?? '').trim().isEmpty ? 'Nama obat wajib diisi.' : null,
            ),
            const SizedBox(height: 12),
            _twoColOrStack(
              context,
              TextFormField(
                controller: _skuController,
                decoration: InputDecoration(
                  labelText: 'Kode SKU *',
                  suffixIcon: _loadingSku
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : null,
                ),
                validator: (val) => (val ?? '').trim().isEmpty
                    ? 'Kode SKU wajib diisi.'
                    : null,
              ),
              DropdownButtonFormField<String>(
                key: ValueKey<String>(_satuanDasar),
                initialValue: _satuanDasar,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Satuan Dasar *',
                  helperText: _lockSatuanDasar
                      ? 'Terkunci: obat sudah memiliki mutasi stok.'
                      : null,
                ),
                items: satuanDasarItems
                    .map(
                      (s) => DropdownMenuItem<String>(
                        value: s,
                        child: Text(s),
                      ),
                    )
                    .toList(),
                onChanged: _lockSatuanDasar
                    ? null
                    : (val) {
                        if (val != null) _onSatuanDasarChanged(val);
                      },
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<GolonganObat>(
              key: ValueKey<GolonganObat>(_golonganObat),
              initialValue: _golonganObat,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Golongan Obat (BPOM) *',
              ),
              items: GolonganObat.values
                  .map(
                    (g) => DropdownMenuItem<GolonganObat>(
                      value: g,
                      child: Text(g.label),
                    ),
                  )
                  .toList(),
              onChanged: (val) {
                if (val != null) _onGolonganChanged(val);
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<JenisSp>(
              key: ValueKey<JenisSp>(_jenisSp),
              initialValue: _jenisSp,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Jenis Surat Pesanan (SP)',
              ),
              items: spOptions
                  .map(
                    (sp) => DropdownMenuItem<JenisSp>(
                      value: sp,
                      child: Text(sp.label),
                    ),
                  )
                  .toList(),
              onChanged: _golonganObat.isNpp
                  ? null
                  : (val) {
                      if (val != null) {
                        setState(() {
                          _jenisSp = val;
                          if (val != JenisSp.reguler && _isOwa) {
                            _isOwa = false;
                            if (_golonganObat == GolonganObat.keras) {
                              _wajibResep = true;
                            }
                          }
                        });
                      }
                    },
            ),
            const SizedBox(height: 10),
            const InfoBannerBox(
              text:
                  'Jenis SP menentukan format surat pesanan dan pencatatan khusus (Prekursor, OOT, Psikotropika, Narkotika).',
            ),
            const SizedBox(height: 12),
            SegmentedToggle(
              label: 'Memerlukan Resep',
              leftLabel: 'Wajib',
              rightLabel: 'Tidak Wajib',
              isLeftSelected: _wajibResep,
              locked: _golonganObat.isNpp,
              helperText: _golonganObat == GolonganObat.keras
                  ? 'Wajib Resep dan OWA saling meniadakan; aktifkan OWA hanya untuk Obat Keras SP Reguler.'
                  : null,
              onChanged: (val) => setState(() {
                _wajibResep = val;
                if (val && _isOwa) {
                  _isOwa = false;
                }
              }),
            ),
            if (showKerasOotWarning) ...<Widget>[
              const SizedBox(height: 10),
              const InfoBannerBox(
                isWarning: true,
                icon: Icons.warning_amber_rounded,
                text:
                    'Peringatan keras: Obat Keras dengan SP OOT tidak disarankan dijual tanpa resep dokter.',
              ),
            ],
            if (_golonganObat == GolonganObat.keras &&
                _jenisSp == JenisSp.reguler) ...<Widget>[
              const SizedBox(height: 12),
              SegmentedToggle(
                label: 'Termasuk Obat Wajib Apotek (OWA)',
                leftLabel: 'Ya (OWA)',
                rightLabel: 'Bukan OWA',
                isLeftSelected: _isOwa,
                onChanged: (val) => setState(() {
                  _isOwa = val;
                  if (val) {
                    _wajibResep = false;
                  } else if (_golonganObat == GolonganObat.keras) {
                    _wajibResep = true;
                  }
                }),
              ),
              if (_isOwa) ...<Widget>[
                const SizedBox(height: 10),
                TextFormField(
                  controller: _batasOwaController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Batas Maksimal OWA ($_satuanDasar) *',
                    hintText: 'Contoh: 20',
                  ),
                  validator: (val) {
                    if (!_isOwa) return null;
                    final clean = (val ?? '').trim();
                    if (clean.isEmpty) {
                      return 'Batas maksimal OWA wajib diisi (> 0)';
                    }
                    final n = int.tryParse(clean);
                    return (n == null || n <= 0) ? 'Harus angka > 0' : null;
                  },
                ),
              ],
            ],
            const SizedBox(height: 12),
            _twoColOrStack(
              context,
              SegmentedToggle(
                label: 'Status LASA',
                leftLabel: 'LASA',
                rightLabel: 'Biasa',
                isLeftSelected: _isLasa,
                onChanged: (val) => setState(() => _isLasa = val),
              ),
              SegmentedToggle(
                label: 'Lemari Khusus NPP',
                leftLabel: 'Ya',
                rightLabel: 'Tidak',
                isLeftSelected: _lemariKhususNpp,
                locked: _golonganObat.isNpp,
                onChanged: (val) => setState(() => _lemariKhususNpp = val),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: DropdownButtonFormField<KondisiSuhu>(
                    key: ValueKey<KondisiSuhu>(_kondisiSuhu),
                    initialValue: _kondisiSuhu,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Kondisi Suhu Penyimpanan',
                    ),
                    items: KondisiSuhu.values
                        .map(
                          (k) => DropdownMenuItem<KondisiSuhu>(
                            value: k,
                            child: Text(k.label),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val != null) setState(() => _kondisiSuhu = val);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            const _SectionHeading(title: 'Satuan & Harga Jual (Rupiah Bulat)'),
            const SizedBox(height: 10),
            ..._satuanRows.map(_buildSatuanCard),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _tambahSatuanBertingkat,
                icon: const Icon(Icons.add),
                label: const Text('Tambah Satuan Bertingkat'),
              ),
            ),
            const SizedBox(height: 12),
            _twoColOrStack(
              context,
              TextFormField(
                controller: _hargaBeliRefController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Harga Beli Referensi',
                  prefixText: 'Rp ',
                  suffixText: '/$_satuanDasar',
                ),
                validator: (val) {
                  try {
                    parseRupiahInput(
                      val ?? '',
                      fieldName: 'Harga beli referensi',
                    );
                    return null;
                  } on DomainValidationException catch (e) {
                    return e.message;
                  }
                },
              ),
              TextFormField(
                controller: _stokMinimalController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Stok Minimal',
                  suffixText: _satuanDasar,
                ),
                validator: (val) {
                  final clean = (val ?? '').trim();
                  if (clean.isEmpty) return null;
                  final n = int.tryParse(clean);
                  return (n == null || n < 0)
                      ? 'Harus angka >= 0'
                      : null;
                },
              ),
            ),
            const SizedBox(height: 22),
            const _SectionHeading(title: 'Informasi Tambahan'),
            const SizedBox(height: 10),
            TextFormField(
              controller: _zatAktifController,
              decoration: const InputDecoration(
                labelText: 'Zat Aktif',
                hintText: 'Misal: Amoxicillin',
              ),
            ),
            const SizedBox(height: 12),
            _twoColOrStack(
              context,
              DropdownButtonFormField<String?>(
                key: ValueKey<String?>(_bentukSediaan),
                initialValue: _bentukSediaan,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Bentuk Sediaan',
                ),
                items: <DropdownMenuItem<String?>>[
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Pilih bentuk'),
                  ),
                  ...bentukItems.map(
                    (b) => DropdownMenuItem<String?>(
                      value: b,
                      child: Text(b),
                    ),
                  ),
                ],
                onChanged: (val) => setState(() => _bentukSediaan = val),
              ),
              TextFormField(
                controller: _kekuatanController,
                decoration: const InputDecoration(
                  labelText: 'Kekuatan',
                  hintText: 'Misal: 500 mg',
                ),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<StatusReturPbf>(
              key: ValueKey<StatusReturPbf>(_statusReturPbf),
              initialValue: _statusReturPbf,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Ketentuan Retur ke PBF sebelum ED',
              ),
              items: StatusReturPbf.values
                  .map(
                    (s) => DropdownMenuItem<StatusReturPbf>(
                      value: s,
                      child: Text(s.label),
                    ),
                  )
                  .toList(),
              onChanged: (val) {
                if (val != null) setState(() => _statusReturPbf = val);
              },
            ),
            if (_statusReturPbf == StatusReturPbf.batasHari) ...<Widget>[
              const SizedBox(height: 12),
              TextFormField(
                controller: _batasReturHariController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Batas Hari Retur Sebelum ED *',
                  hintText: 'Misal: 90 atau 120',
                  suffixText: 'hari',
                ),
                validator: (val) {
                  if (_statusReturPbf != StatusReturPbf.batasHari) return null;
                  final n = int.tryParse((val ?? '').trim());
                  return (n == null || n <= 0) ? 'Isi angka > 0 hari' : null;
                },
              ),
            ],
            const SizedBox(height: 12),
            SegmentedToggle(
              label: 'Status Penjualan',
              leftLabel: 'Dijual',
              rightLabel: 'Tidak Dijual',
              isLeftSelected: _statusDijual,
              onChanged: (val) => setState(() => _statusDijual = val),
            ),
            const SizedBox(height: 12),
            if (_rakList.isNotEmpty)
              DropdownButtonFormField<String?>(
                initialValue:
                    _rakList.any((r) => r.id == _rakId) ? _rakId : null,
                decoration: const InputDecoration(
                  labelText: 'Rak Penyimpanan',
                ),
                items: <DropdownMenuItem<String?>>[
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Tidak ditentukan'),
                  ),
                  ..._rakList.map(
                    (r) => DropdownMenuItem<String?>(
                      value: r.id,
                      child: Text(
                        '${r.nama} (${r.kode})'
                        '${r.isAktif ? '' : ' · Nonaktif'}',
                      ),
                    ),
                  ),
                ],
                onChanged: (val) => setState(() {
                  _rakId = val;
                  final picked =
                      val == null ? null : _rakList.firstWhere((r) => r.id == val);
                  _lokasiRakController.text = picked?.nama ?? '';
                }),
              )
            else
              TextFormField(
                controller: _lokasiRakController,
                decoration: const InputDecoration(
                  labelText: 'Lokasi Rak Penyimpanan',
                  hintText: 'Misal: Gudang Utama - Rak 1',
                ),
              ),
            if ((_jenisSp == JenisSp.narkotika ||
                    _jenisSp == JenisSp.psikotropika) &&
                !_rakTerkunciTerpilih) ...<Widget>[
              const SizedBox(height: 8),
              InfoBannerBox(
                isWarning: true,
                icon: Icons.lock_open_outlined,
                text: _rakId == null
                    ? 'Obat NPP wajib ditempatkan di rak berpenanda lemari '
                        'terkunci. Pilih rak yang sesuai sebelum menyimpan.'
                    : 'Rak yang dipilih bukan lemari terkunci. Obat NPP akan '
                        'masuk daftar "perlu dirapikan" sampai dipindahkan.',
              ),
            ],
            const SizedBox(height: 12),
            TextFormField(
              controller: _kategoriTerapiController,
              decoration: const InputDecoration(
                labelText: 'Kategori Terapi',
              ),
            ),
            const SizedBox(height: 12),
            _twoColOrStack(
              context,
              TextFormField(
                controller: _nieBpomController,
                decoration: const InputDecoration(
                  labelText: 'Nomor Izin Edar (NIE BPOM)',
                ),
              ),
              TextFormField(
                controller: _pabrikController,
                decoration: const InputDecoration(
                  labelText: 'Pabrik / Prinsipal',
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _indikasiController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Indikasi',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _catatanController,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Catatan Lainnya',
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildSatuanCard(_SatuanFormRow row) {
    final isLockedSatuan = _lockedSatuanIds.contains(row.id);
    return Padding(
      key: ValueKey<String>(row.id),
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      row.isSatuanDasar
                          ? 'Satuan Dasar ($_satuanDasar)'
                          : 'Satuan Bertingkat',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.brandBlue,
                      ),
                    ),
                  ),
                  if (isLockedSatuan)
                    const Padding(
                      padding: EdgeInsets.only(right: 6),
                      child: StatusPill(
                        text: 'Terkunci (Dipakai)',
                        color: Color(0xFF475569),
                      ),
                    ),
                  if (!row.isSatuanDasar)
                    IconButton(
                      tooltip: isLockedSatuan
                          ? 'Satuan sudah dipakai di transaksi/pembelian'
                          : 'Hapus satuan',
                      onPressed: isLockedSatuan ? null : () => _hapusSatuan(row),
                      icon: Icon(
                        isLockedSatuan
                            ? Icons.lock_outline
                            : Icons.delete_outline,
                        color: isLockedSatuan
                            ? AppTheme.textSecondary
                            : AppTheme.dangerRed,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              _twoColOrStack(
                context,
                TextFormField(
                  controller: row.namaController,
                  readOnly: row.isSatuanDasar,
                  decoration: const InputDecoration(
                    labelText: 'Nama Satuan *',
                  ),
                  validator: (val) => (val ?? '').trim().isEmpty
                      ? 'Nama satuan wajib'
                      : null,
                ),
                TextFormField(
                  controller: row.faktorController,
                  readOnly: row.isSatuanDasar,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Isi ($_satuanDasar) *',
                  ),
                  validator: (val) {
                    if (row.isSatuanDasar) return null;
                    final n = int.tryParse((val ?? '').trim());
                    return (n == null || n < 1) ? 'Min 1' : null;
                  },
                ),
              ),
              const SizedBox(height: 10),
              _twoColOrStack(
                context,
                TextFormField(
                  controller: row.hargaController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Harga Jual',
                    prefixText: 'Rp ',
                  ),
                  validator: (val) {
                    try {
                      parseRupiahInput(val ?? '', fieldName: 'Harga jual');
                      return null;
                    } on DomainValidationException catch (e) {
                      return e.message;
                    }
                  },
                ),
                TextFormField(
                  controller: row.barcodeController,
                  decoration: InputDecoration(
                    labelText: 'Barcode (Opsional)',
                    suffixIcon: IconButton(
                      tooltip: 'Scan Barcode',
                      onPressed: () => _scanBarcodeForRow(row),
                      icon: const Icon(Icons.qr_code_scanner),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: <Widget>[
                  FilterChip(
                    label: const Text('Default Jual'),
                    selected: row.isJualDefault,
                    onSelected: (_) => _setDefaultJual(row),
                  ),
                  FilterChip(
                    label: const Text('Default Beli'),
                    selected: row.isBeliDefault,
                    onSelected: (_) => _setDefaultBeli(row),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: AppTheme.brandBlue,
      ),
    );
  }
}
