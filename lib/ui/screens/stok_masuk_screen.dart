import 'package:material_ui/material_ui.dart';

import '../../data/repositories/stok_repository.dart';
import '../../domain/enums/farmasi_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/obat.dart';
import '../../domain/utils/rupiah.dart';
import '../../domain/utils/satuan_converter.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';
import '../widgets/sticky_save_bar.dart';

class StokMasukScreen extends StatefulWidget {
  const StokMasukScreen({
    super.key,
    required this.obatWithSatuan,
    required this.stokRepository,
    this.clock,
  });

  final ObatWithSatuan obatWithSatuan;
  final StokRepository stokRepository;
  final DateTime Function()? clock;

  @override
  State<StokMasukScreen> createState() => _StokMasukScreenState();
}

class _StokMasukScreenState extends State<StokMasukScreen> {
  final _formKey = GlobalKey<FormState>();
  final _batchController = TextEditingController();
  final _edController = TextEditingController();
  final _qtyController = TextEditingController(text: '1');
  final _hargaBeliController = TextEditingController();
  final _noDokumenController = TextEditingController();
  final _sumberController = TextEditingController();
  final _catatanController = TextEditingController();

  JenisMutasi _jenisMutasi = JenisMutasi.saldoAwal;
  late SatuanObat _selectedSatuan;
  bool _isSaving = false;
  String? _errorMessage;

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

  List<SatuanObat> get _satuanList => widget.obatWithSatuan.satuanList;
  Obat get _obat => widget.obatWithSatuan.obat;

  @override
  void initState() {
    super.initState();
    _selectedSatuan = _satuanList.firstWhere(
      (s) => s.isSatuanBeliDefault,
      orElse: () => _satuanList.first,
    );
    _updateSatuanDanHargaBeli(_selectedSatuan);
  }

  void _updateSatuanDanHargaBeli(SatuanObat satuan) {
    _selectedSatuan = satuan;
    _hargaBeliController.text =
        '${_obat.hargaBeliReferensi * satuan.faktorKeDasar}';
  }

  @override
  void dispose() {
    _batchController.dispose();
    _edController.dispose();
    _qtyController.dispose();
    _hargaBeliController.dispose();
    _noDokumenController.dispose();
    _sumberController.dispose();
    _catatanController.dispose();
    super.dispose();
  }

  String _previewEdText() {
    final raw = _edController.text.trim();
    if (raw.isEmpty) return 'Masukkan MM/YYYY (misal 02/2028) atau YYYY-MM-DD';
    try {
      final iso = parseTanggalEd(raw);
      return 'Tersimpan sebagai akhir bulan/tanggal: $iso (${formatTanggalId(iso)})';
    } on DomainValidationException catch (e) {
      return e.message;
    }
  }

  int? _previewQtyDasar() {
    final qty = int.tryParse(_qtyController.text.trim());
    if (qty == null || qty <= 0) return null;
    return konversiKeSatuanDasar(
      qtyInput: qty,
      faktorKeDasar: _selectedSatuan.faktorKeDasar,
    );
  }

  Future<void> _pickTanggalEd() async {
    final now = (widget.clock ?? DateTime.now)();
    final picked = await showDatePicker(
      context: context,
      initialDate: now.add(const Duration(days: 365)),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _edController.text = formatIsoDate(picked);
    });
  }

  Future<void> _simpan() async {
    if (_isSaving) return;
    setState(() => _errorMessage = null);
    if (!_formKey.currentState!.validate()) return;

    try {
      final qtyInput = int.tryParse(_qtyController.text.trim()) ?? 0;
      final hargaBeli = parseRupiahInput(
        _hargaBeliController.text,
        fieldName: 'Harga beli',
      );
      setState(() => _isSaving = true);
      await widget.stokRepository.catatStokMasuk(
        obatId: _obat.id,
        jenisMutasi: _jenisMutasi,
        nomorBatch: _batchController.text,
        tanggalEdInput: _edController.text,
        satuan: _selectedSatuan,
        qtyInput: qtyInput,
        hargaBeliSatuanInput: hargaBeli,
        noDokumenRef: _noDokumenController.text,
        sumberAtauTujuan: _sumberController.text,
        catatan: _catatanController.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _isSaving = false;
      });
    } on BatchStatusException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _isSaving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Gagal mencatat stok masuk: $e';
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final qtyDasar = _previewQtyDasar();
    final jenisMasukOptions = JenisMutasi.values
        .where((j) => j.isManualStokMasukAllowed)
        .toList();

    return PopScope(
      canPop: !_isSaving,
      child: Scaffold(
        backgroundColor: AppTheme.canvasBg,
        appBar: AppBar(
          title: const Text('Catat Stok Masuk'),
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
            label: 'Simpan Stok Masuk',
            isSaving: _isSaving,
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
            const InfoBannerBox(
              icon: Icons.info_outline,
              text:
                  'Jalur stok masuk manual hanya untuk Saldo Awal. Penerimaan PBF wajib lewat modul Pembelian PBF dan penyesuaian lewat Stok Opname.',
            ),
            const SizedBox(height: 12),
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
              decoration: const InputDecoration(labelText: 'Jenis Mutasi Masuk'),
              items: jenisMasukOptions
                  .map(
                    (j) => DropdownMenuItem<JenisMutasi>(
                      value: j,
                      child: Text(j.label),
                    ),
                  )
                  .toList(),
              onChanged: (val) {
                if (val != null) setState(() => _jenisMutasi = val);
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
                    setState(() => _updateSatuanDanHargaBeli(val));
                  }
                },
              ),
              TextFormField(
                controller: _qtyController,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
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
                    'Konversi ke satuan dasar: $qtyDasar ${_obat.satuanDasar} (${_qtyController.text.trim()} x ${_selectedSatuan.faktorKeDasar}).',
              ),
            ],
            const SizedBox(height: 12),
            TextFormField(
              controller: _batchController,
              decoration: const InputDecoration(
                labelText: 'Nomor Batch *',
                hintText: 'Misal: B2026-01',
              ),
              validator: (val) => (val ?? '').trim().isEmpty
                  ? 'Nomor batch wajib diisi.'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _edController,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Tanggal Kedaluwarsa (ED) *',
                hintText: 'MM/YYYY atau YYYY-MM-DD',
                suffixIcon: IconButton(
                  tooltip: 'Pilih di kalender',
                  onPressed: _pickTanggalEd,
                  icon: const Icon(Icons.calendar_today_outlined),
                ),
              ),
              validator: (val) {
                try {
                  parseTanggalEd(val ?? '');
                  return null;
                } on DomainValidationException catch (e) {
                  return e.message;
                }
              },
            ),
            const SizedBox(height: 8),
            InfoBannerBox(text: _previewEdText()),
            const SizedBox(height: 12),
            TextFormField(
              controller: _hargaBeliController,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'Harga Beli per ${_selectedSatuan.namaSatuan}',
                helperText:
                    'Referensi: ${formatRupiah(_obat.hargaBeliReferensi)} / ${_obat.satuanDasar} (x${_selectedSatuan.faktorKeDasar})',
                prefixText: 'Rp ',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _noDokumenController,
              decoration: const InputDecoration(
                labelText: 'No. Dokumen / Faktur (Opsional)',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _sumberController,
              decoration: const InputDecoration(
                labelText: 'Sumber / PBF (Opsional)',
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
}
