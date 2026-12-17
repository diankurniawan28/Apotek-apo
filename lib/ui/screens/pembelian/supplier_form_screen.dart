import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../data/repositories/supplier_repository.dart';
import '../../../domain/enums/pembelian_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/supplier.dart';
import '../../../domain/utils/tanggal_ed_parser.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';
import '../../widgets/sticky_save_bar.dart';

class SupplierFormScreen extends StatefulWidget {
  const SupplierFormScreen({
    super.key,
    required this.supplierRepository,
    this.existing,
    this.clock,
  });

  final SupplierRepository supplierRepository;
  final Supplier? existing;
  final DateTime Function()? clock;

  @override
  State<SupplierFormScreen> createState() => _SupplierFormScreenState();
}

class _SupplierFormScreenState extends State<SupplierFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _scrollController = ScrollController();
  final _uuid = const Uuid();

  late final TextEditingController _kodeCtrl;
  late final TextEditingController _namaCtrl;
  late final TextEditingController _noIzinPbfCtrl;
  late final TextEditingController _noCdobCtrl;
  late final TextEditingController _tglCdobCtrl;
  late final TextEditingController _noIzinNarkotikaCtrl;
  late final TextEditingController _alamatCtrl;
  late final TextEditingController _teleponCtrl;
  late final TextEditingController _salesCtrl;
  late final TextEditingController _npwpCtrl;
  late final TextEditingController _terminCtrl;
  late final TextEditingController _catatanCtrl;

  late JenisPemasok _jenisPemasok;
  bool _isSaving = false;
  String? _errorMessage;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _kodeCtrl = TextEditingController(text: e?.kodeSupplier ?? '');
    _namaCtrl = TextEditingController(text: e?.namaSupplier ?? '');
    _noIzinPbfCtrl = TextEditingController(text: e?.noIzinPbf ?? '');
    _noCdobCtrl = TextEditingController(text: e?.noSertifikatCdob ?? '');
    _tglCdobCtrl = TextEditingController(text: e?.tglBerlakuCdob ?? '');
    _noIzinNarkotikaCtrl = TextEditingController(
      text: e?.noIzinKhususNarkotika ?? '',
    );
    _alamatCtrl = TextEditingController(text: e?.alamat ?? '');
    _teleponCtrl = TextEditingController(text: e?.telepon ?? '');
    _salesCtrl = TextEditingController(text: e?.namaSales ?? '');
    _npwpCtrl = TextEditingController(text: e?.npwp ?? '');
    _terminCtrl = TextEditingController(text: '${e?.terminHariDefault ?? 0}');
    _catatanCtrl = TextEditingController(text: e?.catatan ?? '');
    _jenisPemasok = e?.jenisPemasok ?? JenisPemasok.pbfResmi;

    if (e == null) {
      _loadNextCode();
    }
  }

  Future<void> _loadNextCode() async {
    final code = await widget.supplierRepository.generateNextKodeSupplier();
    if (!mounted) return;
    if (_kodeCtrl.text.trim().isEmpty) {
      setState(() => _kodeCtrl.text = code);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _kodeCtrl.dispose();
    _namaCtrl.dispose();
    _noIzinPbfCtrl.dispose();
    _noCdobCtrl.dispose();
    _tglCdobCtrl.dispose();
    _noIzinNarkotikaCtrl.dispose();
    _alamatCtrl.dispose();
    _teleponCtrl.dispose();
    _salesCtrl.dispose();
    _npwpCtrl.dispose();
    _terminCtrl.dispose();
    _catatanCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickCdobDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() => _tglCdobCtrl.text = formatIsoDate(picked));
  }

  Future<void> _save() async {
    setState(() => _errorMessage = null);
    if (!_formKey.currentState!.validate()) return;

    final terminRaw = _terminCtrl.text.trim();
    final termin = terminRaw.isEmpty ? 0 : (int.tryParse(terminRaw) ?? -1);
    if (termin < 0) {
      setState(
        () => _errorMessage = 'Termin kredit default wajib bilangan >= 0.',
      );
      return;
    }

    final nowIso = _now().toUtc().toIso8601String();
    final existing = widget.existing;
    final isPbf = _jenisPemasok.isPbf;
    final isPbfNarkotika = _jenisPemasok == JenisPemasok.pbfNarkotika;
    final model = Supplier(
      id: existing?.id ?? _uuid.v4(),
      kodeSupplier: _kodeCtrl.text.trim(),
      namaSupplier: _namaCtrl.text.trim(),
      jenisPemasok: _jenisPemasok,
      noIzinPbf: isPbf ? _noIzinPbfCtrl.text.trim() : null,
      noSertifikatCdob: isPbf ? _noCdobCtrl.text.trim() : null,
      tglBerlakuCdob: isPbf ? _tglCdobCtrl.text.trim() : null,
      noIzinKhususNarkotika:
          isPbfNarkotika ? _noIzinNarkotikaCtrl.text.trim() : null,
      alamat: _alamatCtrl.text.trim(),
      telepon: _teleponCtrl.text.trim(),
      namaSales: _salesCtrl.text.trim(),
      npwp: _npwpCtrl.text.trim(),
      terminHariDefault: termin,
      catatan: _catatanCtrl.text.trim(),
      isAktif: existing?.isAktif ?? true,
      createdAt: existing?.createdAt ?? nowIso,
      updatedAt: nowIso,
    );

    setState(() => _isSaving = true);
    try {
      await widget.supplierRepository.saveSupplier(model);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _isSaving = false;
      });
      _scrollTop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Gagal menyimpan supplier: $e';
        _isSaving = false;
      });
      _scrollTop();
    }
  }

  Future<void> _toggleArchive() async {
    final existing = widget.existing;
    if (existing == null) return;
    setState(() => _isSaving = true);
    try {
      if (existing.isAktif) {
        await widget.supplierRepository.arsipkanSupplier(existing.id);
      } else {
        await widget.supplierRepository.aktifkanKembaliSupplier(existing.id);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Gagal memperbarui status supplier: $e';
        _isSaving = false;
      });
    }
  }

  void _scrollTop() {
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
    final isEdit = widget.existing != null;
    final isArchived = widget.existing != null && !widget.existing!.isAktif;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: Text(isEdit ? 'Ubah Supplier' : 'Tambah Supplier'),
      ),
      bottomNavigationBar: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: StickySaveBar(
          label: isEdit ? 'Simpan Perubahan' : 'Simpan Supplier',
          isSaving: _isSaving,
          onPressed: _save,
        ),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          controller: _scrollController,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: <Widget>[
            if (_errorMessage != null) ...<Widget>[
              InfoBannerBox(
                isWarning: true,
                icon: Icons.error_outline,
                text: _errorMessage!,
              ),
              const SizedBox(height: 12),
            ],
            if (isArchived) ...<Widget>[
              const InfoBannerBox(
                isWarning: true,
                icon: Icons.archive_outlined,
                text:
                    'Supplier ini sedang diarsipkan dan tidak dapat dipilih untuk SP atau faktur baru.',
              ),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: _kodeCtrl,
              decoration: const InputDecoration(labelText: 'Kode Supplier *'),
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Kode supplier wajib diisi' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _namaCtrl,
              decoration: const InputDecoration(
                labelText: 'Nama Supplier / PBF *',
                hintText: 'Contoh: PT Enseval Putera Megatrading',
              ),
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Nama supplier wajib diisi' : null,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<JenisPemasok>(
              key: ValueKey<JenisPemasok>(_jenisPemasok),
              initialValue: _jenisPemasok,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Jenis Pemasok *'),
              items: JenisPemasok.values
                  .map(
                    (j) => DropdownMenuItem<JenisPemasok>(
                      value: j,
                      child: Text(j.label),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _jenisPemasok = v);
              },
            ),
            const SizedBox(height: 10),
            InfoBannerBox(
              isWarning: !_jenisPemasok.isPbf,
              text: _jenisPemasok == JenisPemasok.pbfNarkotika
                  ? 'PBF Izin Khusus Narkotika: diperbolehkan memasok semua golongan obat termasuk Narkotika & Psikotropika.'
                  : (_jenisPemasok == JenisPemasok.pbfResmi
                      ? 'PBF Resmi: dapat memasok obat bebas, keras, OOT, prekursor, dan psikotropika (tidak boleh Narkotika).'
                      : 'Non-PBF / Distributor Alkes: hanya untuk Alkes/BMHP, Kosmetik/PKRT, atau Suplemen Kesehatan. Pengadaan obat diblokir otomatis.'),
            ),
            const SizedBox(height: 12),
            if (_jenisPemasok.isPbf) ...<Widget>[
              TextFormField(
                controller: _noIzinPbfCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nomor Izin PBF (CDOB)',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextFormField(
                      controller: _noCdobCtrl,
                      decoration: const InputDecoration(
                        labelText: 'No. Sertifikat CDOB',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _tglCdobCtrl,
                      decoration: InputDecoration(
                        labelText: 'Berlaku CDOB',
                        hintText: 'YYYY-MM-DD',
                        suffixIcon: IconButton(
                          tooltip: 'Pilih tanggal berlaku CDOB',
                          onPressed: _pickCdobDate,
                          icon: const Icon(Icons.calendar_today_outlined),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            if (_jenisPemasok == JenisPemasok.pbfNarkotika) ...<Widget>[
              TextFormField(
                controller: _noIzinNarkotikaCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nomor Izin Khusus Penyaluran Narkotika',
                ),
              ),
              const SizedBox(height: 12),
            ],
            Row(
              children: <Widget>[
                Expanded(
                  child: TextFormField(
                    controller: _teleponCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Telepon'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _terminCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Termin Default (hari)',
                      hintText: '0 = Tunai',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _salesCtrl,
              decoration: const InputDecoration(
                labelText: 'Nama Sales / PIC',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _npwpCtrl,
              decoration: const InputDecoration(labelText: 'NPWP'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _alamatCtrl,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Alamat'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _catatanCtrl,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Catatan'),
            ),
            if (isEdit) ...<Widget>[
              const SizedBox(height: 18),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: isArchived
                      ? AppTheme.submitTeal
                      : AppTheme.dangerRed,
                  side: BorderSide(
                    color: isArchived
                        ? AppTheme.submitTeal
                        : AppTheme.dangerRed,
                  ),
                ),
                onPressed: _isSaving ? null : _toggleArchive,
                icon: Icon(
                  isArchived
                      ? Icons.unarchive_outlined
                      : Icons.archive_outlined,
                ),
                label: Text(
                  isArchived ? 'Aktifkan Kembali Supplier' : 'Arsipkan Supplier',
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
