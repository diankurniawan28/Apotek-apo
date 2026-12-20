import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/obat_repository.dart';
import '../../../data/repositories/pengguna_repository.dart';
import '../../../data/repositories/resep_repository.dart';
import '../../../domain/enums/fase4_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/obat.dart';
import '../../../domain/models/pengguna.dart';
import '../../../domain/models/resep.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../domain/utils/tanggal_ed_parser.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';
import '../../widgets/sticky_save_bar.dart';

class ResepFormScreen extends StatefulWidget {
  const ResepFormScreen({
    super.key,
    required this.resepRepository,
    required this.obatRepository,
    required this.penggunaRepository,
    this.existing,
    this.clock,
  });

  final ResepRepository resepRepository;
  final ObatRepository obatRepository;
  final PenggunaRepository penggunaRepository;
  final ResepDetail? existing;
  final DateTime Function()? clock;

  @override
  State<ResepFormScreen> createState() => _ResepFormScreenState();
}

class _ResepFormScreenState extends State<ResepFormScreen> {
  final _scrollController = ScrollController();
  final _tanggalResepCtrl = TextEditingController();
  final _namaPasienCtrl = TextEditingController();
  final _usiaCtrl = TextEditingController();
  final _beratBadanCtrl = TextEditingController();
  final _alamatPasienCtrl = TextEditingController();
  final _noHpPasienCtrl = TextEditingController();
  final _namaDokterCtrl = TextEditingController();
  final _sipDokterCtrl = TextEditingController();
  final _alamatDokterCtrl = TextEditingController();
  final _telpDokterCtrl = TextEditingController();
  final _iterDokterCtrl = TextEditingController(text: '0');
  final _tuslahCtrl = TextEditingController(text: '0');
  final _catatanCtrl = TextEditingController();

  JenisResep _jenisResep = JenisResep.biasa;
  String? _jenisKelamin;
  bool _parafDokterAda = false;
  bool _resepAsliTersimpan = true;

  List<ObatSummary> _obatList = const <ObatSummary>[];
  List<Pengguna> _kefarmasianUsers = const <Pengguna>[];
  String? _selectedAktorId;
  final List<_ResepDraftItem> _items = <_ResepDraftItem>[];

  bool _loading = true;
  bool _saving = false;
  Resep? _diterima;
  String? _error;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  int get _jumlahItemRacikan => _items.where((i) => i.isRacikan).length;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing?.resep;
    if (ex != null) {
      // Hanya prefill dari resep yang sudah tersimpan; form baru selalu kosong (wajib input manual).
      _tanggalResepCtrl.text = ex.tanggalResep;
      _jenisResep = ex.jenisResep;
      _namaPasienCtrl.text = ex.namaPasien;
      _usiaCtrl.text = ex.usiaTahun != null ? '${ex.usiaTahun}' : '';
      _jenisKelamin = ex.jenisKelamin;
      _beratBadanCtrl.text = ex.beratBadanGram != null
          ? '${ex.beratBadanGram}'
          : '';
      _alamatPasienCtrl.text = ex.alamatPasien ?? '';
      _noHpPasienCtrl.text = ex.noHpPasien ?? '';
      _namaDokterCtrl.text = ex.namaDokter;
      _sipDokterCtrl.text = ex.sipDokter ?? '';
      _alamatDokterCtrl.text = ex.alamatDokter ?? '';
      _telpDokterCtrl.text = ex.telpDokter ?? '';
      _parafDokterAda = ex.parafDokterAda;
      _resepAsliTersimpan = ex.resepAsliTersimpan;
      _iterDokterCtrl.text = '${ex.jumlahIterDokter}';
      _tuslahCtrl.text = '${ex.tuslahEmbalase}';
      _catatanCtrl.text = ex.catatan ?? '';
    }
    _initData();
  }

  Future<void> _initData() async {
    try {
      final obats = await widget.obatRepository.listObatSummaries(
        hariIni: _now(),
      );
      final users = await widget.penggunaRepository.listPengguna(
        hanyaAktif: true,
      );
      final kefarmasian = users
          .where((u) => u.peran.isTenagaKefarmasian)
          .toList();
      if (widget.existing != null) {
        for (final itemDetail in widget.existing!.items) {
          final ob = await widget.obatRepository.getObatWithSatuan(
            itemDetail.item.obatId,
          );
          if (ob != null && ob.satuanList.isNotEmpty) {
            final sat = ob.satuanList.firstWhere(
              (s) => s.id == itemDetail.item.satuanId,
              orElse: () => ob.satuanList.first,
            );
            _items.add(
              _ResepDraftItem(
                obat: ob.obat,
                satuan: sat,
                qtyInput: itemDetail.item.qtyInput,
                signa: itemDetail.item.signa ?? '',
                aturanPakai: itemDetail.item.aturanPakai ?? '',
                isRacikan: itemDetail.item.isRacikan,
              ),
            );
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _obatList = obats.items;
        _kefarmasianUsers = kefarmasian;
        if (kefarmasian.isNotEmpty) {
          _selectedAktorId = kefarmasian.first.id;
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat master obat: $e';
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _tanggalResepCtrl.dispose();
    _namaPasienCtrl.dispose();
    _usiaCtrl.dispose();
    _beratBadanCtrl.dispose();
    _alamatPasienCtrl.dispose();
    _noHpPasienCtrl.dispose();
    _namaDokterCtrl.dispose();
    _sipDokterCtrl.dispose();
    _alamatDokterCtrl.dispose();
    _telpDokterCtrl.dispose();
    _iterDokterCtrl.dispose();
    _tuslahCtrl.dispose();
    _catatanCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickTanggalResep() async {
    final now = _now();
    final parsed = DateTime.tryParse(_tanggalResepCtrl.text.trim());
    final initialDate = parsed != null && !parsed.isAfter(now) ? parsed : now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year, now.month, now.day),
    );
    if (picked == null || !mounted) return;
    setState(() => _tanggalResepCtrl.text = formatIsoDate(picked));
  }

  Future<void> _openTambahItemDialog() async {
    if (_obatList.isEmpty) {
      setState(() => _error = 'Belum ada obat aktif di Master Obat.');
      return;
    }
    var selectedSummary = _obatList.first;
    var selectedSatuan = selectedSummary.satuanList.firstWhere(
      (s) => s.isSatuanJualDefault,
      orElse: () => selectedSummary.satuanList.first,
    );
    final qtyCtrl = TextEditingController(text: '1');
    final signaCtrl = TextEditingController();
    final aturanCtrl = TextEditingController();
    var isRacikan = _jenisResep == JenisResep.racikan;
    String? dlgErr;

    final added = await showDialog<_ResepDraftItem>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          qtyCtrl.dispose();
          signaCtrl.dispose();
          aturanCtrl.dispose();
        },
        child: StatefulBuilder(
          builder: (ctx, setDlgState) => AlertDialog(
            title: const Text('Tambah Obat ke Resep'),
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
                    key: ValueKey<String>(selectedSummary.obat.id),
                    initialValue: selectedSummary.obat.id,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Obat *'),
                    items: _obatList
                        .map(
                          (s) => DropdownMenuItem<String>(
                            value: s.obat.id,
                            child: Text(
                              '${s.obat.namaObat} (${s.obat.golonganObat.shortLabel})',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (id) {
                      if (id == null) return;
                      final next = _obatList.firstWhere((s) => s.obat.id == id);
                      if (next.satuanList.isEmpty) return;
                      setDlgState(() {
                        selectedSummary = next;
                        selectedSatuan = next.satuanList.firstWhere(
                          (s) => s.isSatuanJualDefault,
                          orElse: () => next.satuanList.first,
                        );
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    key: ValueKey<String>(
                      '${selectedSummary.obat.id}_${selectedSatuan.id}',
                    ),
                    initialValue: selectedSatuan.id,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Satuan *'),
                    items: selectedSummary.satuanList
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
                        selectedSatuan = selectedSummary.satuanList.firstWhere(
                          (s) => s.id == sid,
                        );
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('resep_item_qty_field'),
                    controller: qtyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Jumlah *'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('resep_item_signa_field'),
                    controller: signaCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Signa (misal: S 3 dd 1 tab pc)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('resep_item_aturan_field'),
                    controller: aturanCtrl,
                    decoration: const InputDecoration(
                      labelText:
                          'Aturan Pakai (misal: 3x sehari sesudah makan)',
                    ),
                  ),
                  const SizedBox(height: 6),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: isRacikan,
                    onChanged: (v) => setDlgState(() => isRacikan = v ?? false),
                    title: const Text(
                      'Tandai sebagai item racikan',
                      style: TextStyle(fontSize: 13.5),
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
                  final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
                  if (qty <= 0) {
                    setDlgState(() => dlgErr = 'Jumlah obat wajib > 0.');
                    return;
                  }
                  Navigator.of(ctx).pop(
                    _ResepDraftItem(
                      obat: selectedSummary.obat,
                      satuan: selectedSatuan,
                      qtyInput: qty,
                      signa: signaCtrl.text.trim(),
                      aturanPakai: aturanCtrl.text.trim(),
                      isRacikan: isRacikan,
                    ),
                  );
                },
                child: const Text('Tambahkan'),
              ),
            ],
          ),
        ),
      ),
    );
    if (added != null && mounted) {
      setState(() {
        _error = null;
        _items.add(added);
        if (added.isRacikan) {
          _jenisResep = JenisResep.racikan;
        }
      });
    }
  }

  Future<void> _simpan() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final usiaRaw = _usiaCtrl.text.trim();
      final usia = usiaRaw.isEmpty ? null : int.tryParse(usiaRaw);
      if (usiaRaw.isNotEmpty && (usia == null || usia < 0)) {
        throw const DomainValidationException(
          'Usia pasien wajib bilangan bulat >= 0 tahun.',
        );
      }
      final bbRaw = _beratBadanCtrl.text.trim();
      final bb = bbRaw.isEmpty ? null : int.tryParse(bbRaw);
      if (bbRaw.isNotEmpty && (bb == null || bb <= 0)) {
        throw const DomainValidationException(
          'Berat badan pasien wajib bilangan bulat > 0 gram.',
        );
      }
      final iterRaw = _iterDokterCtrl.text.trim();
      final iter = iterRaw.isEmpty ? 0 : (int.tryParse(iterRaw) ?? -1);
      if (iter < 0) {
        throw const DomainValidationException(
          'Jumlah iter dokter wajib bilangan bulat >= 0.',
        );
      }
      final tuslah = parseRupiahInput(
        _tuslahCtrl.text,
        fieldName: 'Tuslah/embalase',
      );

      final detail = await widget.resepRepository.simpanDraftResep(
        resepId: widget.existing?.resep.id,
        tanggalResepInput: _tanggalResepCtrl.text,
        jenisResep: _jenisResep,
        namaPasien: _namaPasienCtrl.text,
        usiaTahun: usia,
        jenisKelamin: _jenisKelamin,
        beratBadanGram: bb,
        alamatPasien: _alamatPasienCtrl.text,
        noHpPasien: _noHpPasienCtrl.text,
        namaDokter: _namaDokterCtrl.text,
        sipDokter: _sipDokterCtrl.text,
        alamatDokter: _alamatDokterCtrl.text,
        telpDokter: _telpDokterCtrl.text,
        parafDokterAda: _parafDokterAda,
        jumlahIterDokter: iter,
        resepAsliTersimpan: _resepAsliTersimpan,
        tuslahEmbalase: tuslah,
        catatan: _catatanCtrl.text,
        items: _items
            .map(
              (i) => ResepItemInput(
                obatId: i.obat.id,
                satuanId: i.satuan.id,
                qtyInput: i.qtyInput,
                signa: i.signa,
                aturanPakai: i.aturanPakai,
                isRacikan: i.isRacikan,
              ),
            )
            .toList(),
        aktorId: _selectedAktorId,
      );
      if (!mounted) return;
      if (widget.existing == null) {
        setState(() {
          _diterima = detail.resep;
          if (detail.namaApotekerSkrining == null &&
              (detail.resep.apotekerSkriningId ?? '').isEmpty &&
              (_selectedAktorId ?? '').isEmpty) {
            _error = 'Petugas kefarmasian belum dipilih.';
          }
        });
        return;
      }
      Navigator.of(context).pop(detail.resep.id);
    } on DomainValidationException catch (e) {
      _onFail(e.message);
    } catch (e) {
      _onFail('Gagal menyimpan resep: $e');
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
    final diterima = _diterima;
    if (diterima != null) {
      return PopScope(
        canPop: false,
        child: Scaffold(
          body: SafeArea(
            child: AlertDialog(
              scrollable: true,
              title: const Text('Resep tersimpan'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Nomor penerimaan dari aplikasi'),
                  Text(diterima.nomorResep, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 12),
                  const Text(
                    'Catat nomor RSP ini pada penanda penerimaan yang menyertai resep asli '
                    'sebelum memilih resep lagi. Untuk resep senama, gunakan penanda ini '
                    'saat menyerahkan ke kasir dan saat membayar.',
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ],
                ],
              ),
              actions: [
                FilledButton(
                  key: const Key('rsp-sudah-dicatat-btn'),
                  onPressed: _saving
                      ? null
                      : () async {
                          setState(() => _saving = true);
                          try {
                            await widget.resepRepository.catatBuktiRspTersimpan(
                              resepId: diterima.id,
                              apotekerId: _selectedAktorId ??
                                  diterima.apotekerSkriningId ??
                                  widget.existing?.resep.apotekerSkriningId ??
                                  '',
                            );
                            if (!mounted) return;
                            Navigator.of(context).pop(diterima.id);
                          } catch (e) {
                            if (!mounted) return;
                            setState(() {
                              _saving = false;
                              _error = 'Bukti RSP gagal disimpan: $e';
                            });
                          }
                        },
                  child: const Text('RSP sudah dicatat'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.existing != null ? 'Ubah Draft Resep' : 'Resep Baru',
          ),
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: _saving ? null : () => Navigator.of(context).maybePop(),
          ),
        ),
        body: _loading
            ? const Center(
                child: CircularProgressIndicator(
                  semanticsLabel: 'Memuat master obat',
                ),
              )
            : Column(
                children: <Widget>[
                  Expanded(
                    child: ListView(
                      controller: _scrollController,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                      children: <Widget>[
                        if (_error != null) ...<Widget>[
                          InfoBannerBox(
                            key: const ValueKey<String>(
                              'resep_form_error_banner',
                            ),
                            isWarning: true,
                            icon: Icons.error_outline,
                            text: _error!,
                          ),
                          const SizedBox(height: 12),
                        ],
                        const InfoBannerBox(
                          icon: Icons.edit_calendar_outlined,
                          text:
                              'Tanggal resep wajib diisi manual sesuai tulisan pada resep dokter (tidak diisi otomatis dengan hari ini dan tidak boleh tanggal masa depan).',
                        ),
                        const SizedBox(height: 10),
                        const InfoBannerBox(
                          icon: Icons.vaccines_outlined,
                          text:
                              'BUD racikan dihitung otomatis saat peracikan di halaman detail, mengikuti bentuk sediaan dan batas produksi awal. Etiket dicetak dari halaman detail.',
                        ),
                        const SizedBox(height: 14),
                        const _SectionHeader(
                          icon: Icons.receipt_long_outlined,
                          title: 'Identitas Resep',
                        ),
                        const SizedBox(height: 8),
                        _ResponsiveFieldRow(
                          children: <Widget>[
                            TextField(
                              key: const Key('resep_tanggal_field'),
                              controller: _tanggalResepCtrl,
                              decoration: InputDecoration(
                                labelText: 'Tanggal Resep (YYYY-MM-DD) *',
                                hintText: 'Contoh: 2026-12-06',
                                suffixIcon: IconButton(
                                  tooltip: 'Pilih tanggal resep',
                                  onPressed: _pickTanggalResep,
                                  icon: const Icon(
                                    Icons.calendar_today_outlined,
                                  ),
                                ),
                              ),
                            ),
                            DropdownButtonFormField<JenisResep>(
                              key: ValueKey<JenisResep>(_jenisResep),
                              initialValue: _jenisResep,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Jenis Resep *',
                              ),
                              items: JenisResep.values
                                  .map(
                                    (j) => DropdownMenuItem<JenisResep>(
                                      value: j,
                                      child: Text(j.label),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _jenisResep = v);
                                }
                              },
                            ),
                          ],
                        ),
                        if (_kefarmasianUsers.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 8),
                          DropdownButtonFormField<String>(
                            key: ValueKey<String?>(_selectedAktorId),
                            initialValue: _selectedAktorId,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText:
                                  'Petugas Penerima (Tenaga Kefarmasian) *',
                            ),
                            items: _kefarmasianUsers
                                .map(
                                  (u) => DropdownMenuItem<String>(
                                    value: u.id,
                                    child: Text('${u.nama} (${u.peran.label})'),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) =>
                                setState(() => _selectedAktorId = v),
                          ),
                        ],
                        const SizedBox(height: 16),
                        const _SectionHeader(
                          icon: Icons.person_outline,
                          title: 'Data Pasien',
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          key: const Key('resep_nama_pasien_field'),
                          controller: _namaPasienCtrl,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(
                            labelText: 'Nama Pasien *',
                          ),
                        ),
                        const SizedBox(height: 8),
                        _ResponsiveFieldRow(
                          children: <Widget>[
                            TextField(
                              controller: _usiaCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Usia (tahun)',
                              ),
                            ),
                            DropdownButtonFormField<String?>(
                              key: ValueKey<String?>(_jenisKelamin),
                              initialValue: _jenisKelamin,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Jenis Kelamin',
                              ),
                              items: const <DropdownMenuItem<String?>>[
                                DropdownMenuItem<String?>(
                                  value: null,
                                  child: Text('-'),
                                ),
                                DropdownMenuItem<String?>(
                                  value: 'L',
                                  child: Text('Laki-laki (L)'),
                                ),
                                DropdownMenuItem<String?>(
                                  value: 'P',
                                  child: Text('Perempuan (P)'),
                                ),
                              ],
                              onChanged: (v) =>
                                  setState(() => _jenisKelamin = v),
                            ),
                            TextField(
                              controller: _beratBadanCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'BB (gram)',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _alamatPasienCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Alamat Pasien',
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _noHpPasienCtrl,
                          keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(
                            labelText: 'No. HP Pasien',
                          ),
                        ),
                        const SizedBox(height: 16),
                        const _SectionHeader(
                          icon: Icons.medical_services_outlined,
                          title: 'Data Dokter Penulis Resep',
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          key: const Key('resep_nama_dokter_field'),
                          controller: _namaDokterCtrl,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(
                            labelText: 'Nama Dokter *',
                          ),
                        ),
                        const SizedBox(height: 8),
                        _ResponsiveFieldRow(
                          children: <Widget>[
                            TextField(
                              key: const Key('resep_sip_dokter_field'),
                              controller: _sipDokterCtrl,
                              decoration: const InputDecoration(
                                labelText: 'SIP Dokter',
                              ),
                            ),
                            TextField(
                              controller: _telpDokterCtrl,
                              keyboardType: TextInputType.phone,
                              decoration: const InputDecoration(
                                labelText: 'Telepon Dokter',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _alamatDokterCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Alamat Praktik Dokter',
                          ),
                        ),
                        const SizedBox(height: 8),
                        _ResponsiveFieldRow(
                          children: <Widget>[
                            TextField(
                              controller: _iterDokterCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Jumlah Iter Dokter',
                              ),
                            ),
                            TextField(
                              controller: _tuslahCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Tuslah / Embalase (Rp)',
                                prefixText: 'Rp ',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _parafDokterAda,
                          onChanged: (v) =>
                              setState(() => _parafDokterAda = v ?? false),
                          title: const Text(
                            'Paraf / tanda tangan dokter tertera pada resep',
                            style: TextStyle(fontSize: 13.5),
                          ),
                        ),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _resepAsliTersimpan,
                          onChanged: (v) =>
                              setState(() => _resepAsliTersimpan = v ?? true),
                          title: const Text(
                            'Resep asli diterima dan diarsipkan di apotek',
                            style: TextStyle(fontSize: 13.5),
                          ),
                        ),
                        TextField(
                          controller: _catatanCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Catatan Resep (Opsional)',
                          ),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: <Widget>[
                            const Expanded(
                              child: _SectionHeader(
                                icon: Icons.medication_liquid_outlined,
                                title: 'Daftar Obat Resep',
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton.icon(
                              key: const Key('resep_tambah_item_btn'),
                              onPressed: _openTambahItemDialog,
                              icon: const Icon(Icons.add),
                              label: const Text('Tambah Obat'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (_items.isEmpty)
                          const Card(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: Text(
                                'Belum ada obat di resep ini. Ketuk "Tambah Obat" untuk memilih obat dari master.',
                                style: TextStyle(color: AppTheme.textSecondary),
                              ),
                            ),
                          )
                        else
                          ...List<Widget>.generate(_items.length, (idx) {
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _buildItemCard(idx),
                            );
                          }),
                        if (_jumlahItemRacikan > 0) ...<Widget>[
                          const SizedBox(height: 4),
                          InfoBannerBox(
                            icon: Icons.schedule_outlined,
                            text:
                                '$_jumlahItemRacikan item racikan. BUD dan etiket dihitung otomatis pada halaman detail resep setelah skrining.',
                          ),
                        ],
                      ],
                    ),
                  ),
                  StickySaveBar(
                    label: 'Simpan Draft Resep',
                    isSaving: _saving,
                    onPressed: _simpan,
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildItemCard(int idx) {
    final it = _items[idx];
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          it.obat.namaObat,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      if (it.isRacikan)
                        const StatusPill(
                          text: 'Racikan',
                          color: Color(0xFF6A1B9A),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${it.qtyInput} ${it.satuan.namaSatuan} (${it.qtyInput * it.satuan.faktorKeDasar} ${it.obat.satuanDasar})',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  if (it.signa.isNotEmpty)
                    Text(
                      'Signa: ${it.signa}',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  if (it.aturanPakai.isNotEmpty)
                    Text(
                      'Aturan: ${it.aturanPakai}',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  if (it.isRacikan)
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text(
                        'BUD dihitung otomatis saat peracikan',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.submitTeal,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Hapus item',
              onPressed: () => setState(() => _items.removeAt(idx)),
              icon: const Icon(Icons.delete_outline, color: AppTheme.dangerRed),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Icon(icon, size: 19, color: AppTheme.brandBlue),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppTheme.brandBlue,
            ),
          ),
        ),
      ],
    );
  }
}

class _ResponsiveFieldRow extends StatelessWidget {
  const _ResponsiveFieldRow({required this.children});

  final List<Widget> children;

  static const double _gap = 8;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        final singleColumn = available < 340 || textScale > 1.25;
        final columns = singleColumn ? 1 : 2;
        final itemWidth = columns == 1
            ? available
            : (available - _gap) / columns;
        return Wrap(
          spacing: _gap,
          runSpacing: _gap,
          children: [
            for (final child in children)
              SizedBox(width: itemWidth, child: child),
          ],
        );
      },
    );
  }
}

class _ResepDraftItem {
  const _ResepDraftItem({
    required this.obat,
    required this.satuan,
    required this.qtyInput,
    required this.signa,
    required this.aturanPakai,
    required this.isRacikan,
  });

  final Obat obat;
  final SatuanObat satuan;
  final int qtyInput;
  final String signa;
  final String aturanPakai;
  final bool isRacikan;
}
