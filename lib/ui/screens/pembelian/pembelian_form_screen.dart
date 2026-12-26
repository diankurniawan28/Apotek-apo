import 'package:material_ui/material_ui.dart';

import '../../../data/repositories/obat_repository.dart';
import '../../../data/repositories/pembelian_repository.dart';
import '../../../data/repositories/pengaturan_repository.dart';
import '../../../data/repositories/supplier_repository.dart';
import '../../../domain/enums/farmasi_enums.dart';
import '../../../domain/enums/pembelian_enums.dart';
import '../../../domain/models/domain_exceptions.dart';
import '../../../domain/models/obat.dart';
import '../../../domain/models/pembelian.dart';
import '../../../domain/models/supplier.dart';
import '../../../domain/models/surat_pesanan.dart';
import '../../../domain/utils/pembelian_calculator.dart';
import '../../../domain/utils/pembelian_rules.dart';
import '../../../domain/utils/rupiah.dart';
import '../../../domain/utils/tanggal_ed_parser.dart';
import '../../../data/repositories/ai_review.dart';
import '../../../domain/utils/ai_farmasi_rules.dart';
import '../../../services/gemini_foto_service.dart';
import '../ai/foto.dart';
import '../obat_form_screen.dart';
import '../ai/faktur.dart';
import '../../theme/app_theme.dart';
import '../../widgets/farmasi_badges.dart';

class PembelianFormScreen extends StatefulWidget {
  const PembelianFormScreen({
    super.key,
    required this.pembelianRepository,
    required this.supplierRepository,
    required this.obatRepository,
    required this.pengaturanRepository,
    this.existing,
    this.initialSp,
    this.readInvoice,
    this.clock,
  });

  final Future<AiDraft?> Function()? readInvoice;
  final PembelianRepository pembelianRepository;
  final SupplierRepository supplierRepository;
  final ObatRepository obatRepository;
  final PengaturanRepository pengaturanRepository;
  final PembelianDetail? existing;
  final SuratPesananDetail? initialSp;
  final DateTime Function()? clock;

  @override
  State<PembelianFormScreen> createState() => _PembelianFormScreenState();
}

class _PembelianFormScreenState extends State<PembelianFormScreen> {
  final _scrollController = ScrollController();

  final _nomorFakturCtrl = TextEditingController();
  final _nomorSpRefCtrl = TextEditingController();
  final _tanggalFakturCtrl = TextEditingController();
  final _tanggalTerimaCtrl = TextEditingController();
  final _tanggalJatuhTempoCtrl = TextEditingController();
  final _diskonFakturCtrl = TextEditingController(text: '0');
  final _petugasCtrl = TextEditingController(text: 'Owner');
  final _apotekerCtrl = TextEditingController();
  final _sipaCtrl = TextEditingController();
  final _suhuKulkasCtrl = TextEditingController();
  final _suhuBekuCtrl = TextEditingController();
  final _kondisiVvmKontainerCtrl = TextEditingController();
  final _catatanCtrl = TextEditingController();

  MetodePembayaranPembelian _metodePembayaran =
      MetodePembayaranPembelian.tunai;
  KondisiCoolbox _kondisiCoolbox = KondisiCoolbox.baik;
  StatusVvm? _statusVvm;
  bool _verifikasiFisikSesuai = false;
  String? _draftId;
  bool _savedAnyDraft = false;

  Supplier? _selectedSupplier;
  SuratPesananDetail? _selectedSpDetail;
  List<Supplier> _suppliers = <Supplier>[];
  List<SuratPesananSummary> _availableSps = <SuratPesananSummary>[];
  List<ObatSummary> _obatSummaries = <ObatSummary>[];
  final List<_FakturLineDraft> _lines = <_FakturLineDraft>[];

  bool _loading = true;
  bool _saving = false;
  String? _error;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    final e = widget.existing?.pembelian;
    _draftId = e?.id;
    final todayIso = formatIsoDate(_now());
    _nomorFakturCtrl.text = e?.nomorFaktur ?? '';
    _nomorSpRefCtrl.text =
        e?.nomorSpReferensi ?? widget.initialSp?.suratPesanan.nomorSp ?? '';
    _tanggalFakturCtrl.text = e?.tanggalFaktur ?? todayIso;
    _tanggalTerimaCtrl.text = e?.tanggalTerima ?? todayIso;
    _tanggalJatuhTempoCtrl.text = e?.tanggalJatuhTempo ?? '';
    _diskonFakturCtrl.text = '${e?.diskonFaktur ?? 0}';
    _petugasCtrl.text = e?.petugasPenerima ?? 'Owner';
    _apotekerCtrl.text = e?.namaApotekerVerifikasi ?? '';
    _sipaCtrl.text = e?.nomorSipaVerifikasi ?? '';
    String formatSuhuField(int? s) {
      if (s == null) return '';
      return '${s < 0 ? '-' : ''}${s.abs() ~/ 10},${s.abs() % 10}';
    }
    _suhuKulkasCtrl.text = formatSuhuField(e?.suhuTerimaKulkasCSepuluh);
    _suhuBekuCtrl.text = formatSuhuField(e?.suhuTerimaBekuCSepuluh);
    _kondisiVvmKontainerCtrl.text = e?.kondisiVvmKontainer ?? '';
    _metodePembayaran = e?.metodePembayaran ?? MetodePembayaranPembelian.tunai;
    _kondisiCoolbox = e?.kondisiCoolboxIcepack ?? KondisiCoolbox.baik;
    _statusVvm = e?.statusVvm;
    _verifikasiFisikSesuai = e?.verifikasiFisikSesuai ?? false;
    _catatanCtrl.text = e?.catatan ?? '';

    _selectedSupplier = widget.existing?.supplier ?? widget.initialSp?.supplier;
    _selectedSpDetail = widget.initialSp;
    _initData();
  }

  Future<void> _initData() async {
    try {
      final suppliers = await widget.supplierRepository.listSuppliers();
      final obats = await widget.obatRepository.listObatSummaries(
        hariIni: _now(),
      );
      final pengaturan = await widget.pengaturanRepository.getPengaturan();

      if (widget.existing == null) {
        if (_petugasCtrl.text.trim().isEmpty || _petugasCtrl.text == 'Owner') {
          _petugasCtrl.text = pengaturan.namaKasirDefault;
        }
        if (_apotekerCtrl.text.trim().isEmpty) {
          _apotekerCtrl.text = pengaturan.namaApoteker ?? '';
        }
        if (_sipaCtrl.text.trim().isEmpty) {
          _sipaCtrl.text = pengaturan.nomorSipa ?? '';
        }
      } else {
        if (widget.existing!.pembelian.suratPesananId != null) {
          _selectedSpDetail = await widget.pembelianRepository
              .getSuratPesananDetail(widget.existing!.pembelian.suratPesananId!);
        }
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
              _FakturLineDraft(
                suratPesananItemId: item.suratPesananItemId,
                obat: withSatuan.obat,
                satuan: satuan,
                nomorBatch: item.nomorBatch,
                tanggalEdInput: item.tanggalEd,
                qtyBeliInput: item.qtyBeliInput,
                qtyBonusInput: item.qtyBonusInput,
                hargaBeliSatuan: item.hargaBeliSatuan,
                diskonItem: item.diskonItem,
                ppnMasukanItem: item.ppnMasukanItem,
                konfirmasiEdDekat: item.konfirmasiEdDekat,
                catatan: item.catatan,
              ),
            );
          }
        }
        final legacySuhu = widget.existing!.pembelian.suhuTerimaCSepuluh;
        if (legacySuhu != null) {
          final formatted =
              '${legacySuhu < 0 ? '-' : ''}${legacySuhu.abs() ~/ 10},${legacySuhu.abs() % 10}';
          if (_hasDinginKulkas && !_hasBeku && _suhuKulkasCtrl.text.isEmpty) {
            _suhuKulkasCtrl.text = formatted;
          } else if (_hasBeku && !_hasDinginKulkas && _suhuBekuCtrl.text.isEmpty) {
            _suhuBekuCtrl.text = formatted;
          }
        }
      }

      if (_photo == null && _selectedSupplier == null && suppliers.isNotEmpty) {
        _selectedSupplier = suppliers.first;
      }
      final sps = _selectedSupplier == null
          ? <SuratPesananSummary>[]
          : await widget.pembelianRepository.listSuratPesanan(
              supplierId: _selectedSupplier!.id,
              onlyReceivable: true,
            );

      if (!mounted) return;
      setState(() {
        _suppliers = suppliers;
        _obatSummaries = obats.items;
        _availableSps = sps;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal memuat data faktur: $e';
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _nomorFakturCtrl.dispose();
    _nomorSpRefCtrl.dispose();
    _tanggalFakturCtrl.dispose();
    _tanggalTerimaCtrl.dispose();
    _tanggalJatuhTempoCtrl.dispose();
    _diskonFakturCtrl.dispose();
    _petugasCtrl.dispose();
    _apotekerCtrl.dispose();
    _sipaCtrl.dispose();
    _suhuKulkasCtrl.dispose();
    _suhuBekuCtrl.dispose();
    _kondisiVvmKontainerCtrl.dispose();
    _catatanCtrl.dispose();
    super.dispose();
  }

  void _clearLineSpItemLinks() {
    for (var i = 0; i < _lines.length; i++) {
      final line = _lines[i];
      if (line.suratPesananItemId != null) {
        _lines[i] = _FakturLineDraft(
          suratPesananItemId: null,
          obat: line.obat,
          satuan: line.satuan,
          nomorBatch: line.nomorBatch,
          tanggalEdInput: line.tanggalEdInput,
          qtyBeliInput: line.qtyBeliInput,
          qtyBonusInput: line.qtyBonusInput,
          hargaBeliSatuan: line.hargaBeliSatuan,
          diskonItem: line.diskonItem,
          ppnMasukanItem: line.ppnMasukanItem,
          konfirmasiEdDekat: line.konfirmasiEdDekat,
          catatan: line.catatan,
        );
      }
    }
  }

  Future<void> _onSelectSupplier(Supplier supplier) async {
    final sps = await widget.pembelianRepository.listSuratPesanan(
      supplierId: supplier.id,
      onlyReceivable: true,
    );
    if (!mounted) return;
    setState(() {
      _selectedSupplier = supplier;
      _availableSps = sps;
      if (_selectedSpDetail != null &&
          _selectedSpDetail!.suratPesanan.supplierId != supplier.id) {
        _selectedSpDetail = null;
        _nomorSpRefCtrl.clear();
        _clearLineSpItemLinks();
      }
      if (_metodePembayaran == MetodePembayaranPembelian.tempo) {
        _recalculateDueDate();
      }
    });
  }

  void _recalculateDueDate() {
    final supplier = _selectedSupplier;
    if (supplier == null) return;
    try {
      final fDate = parseTanggalEd(_tanggalFakturCtrl.text);
      final due = parseIsoDateUtc(fDate).add(
        Duration(days: supplier.terminHariDefault),
      );
      _tanggalJatuhTempoCtrl.text = formatIsoDate(due);
    } catch (_) {}
  }

  Future<void> _pickDate(TextEditingController ctrl, {bool recalcDue = false}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      ctrl.text = formatIsoDate(picked);
      if (recalcDue && _metodePembayaran == MetodePembayaranPembelian.tempo) {
        _recalculateDueDate();
      }
    });
  }

  bool get _adaItemCcp => _lines.any((l) => isItemCcp(l.obat));
  bool get _hasDinginKulkas =>
      _lines.any((l) => l.obat.kondisiSuhu == KondisiSuhu.dinginKulkas);
  bool get _hasBeku =>
      _lines.any((l) => l.obat.kondisiSuhu == KondisiSuhu.beku);
  bool get _hasNpp => _lines.any((l) => isItemNpp(l.obat));
  bool get _hasTerkendali =>
      _lines.any((l) => l.obat.jenisSp != JenisSp.reguler);

  HppFakturCalculation? _previewCalculation() {
    if (_lines.isEmpty) return null;
    try {
      final diskonFaktur = parseRupiahInput(
        _diskonFakturCtrl.text,
        fieldName: 'Diskon faktur',
      );
      return hitungFakturDanHpp(
        items: _lines
            .map(
              (l) => HppItemInput(
                qtyBeliInput: l.qtyBeliInput,
                qtyBonusInput: l.qtyBonusInput,
                faktorKonversi: l.satuan.faktorKeDasar,
                hargaBeliSatuan: l.hargaBeliSatuan,
                diskonItem: l.diskonItem,
                ppnMasukanItem: l.ppnMasukanItem,
              ),
            )
            .toList(),
        diskonFaktur: diskonFaktur,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _openItemDialog({
    SuratPesananItem? fromSpItem,
    int? editIndex,
  }) async {
    if (_selectedSupplier == null) {
      setState(() => _error = 'Pilih supplier terlebih dahulu.');
      return;
    }

    final existingLine = editIndex != null ? _lines[editIndex] : null;
    final spObatIds = _selectedSpDetail?.items.map((i) => i.obatId).toSet();
    final allowedObats = _obatSummaries
        .where((s) {
          if (_selectedSpDetail != null) {
            final sp = _selectedSpDetail!.suratPesanan;
            if (s.obat.jenisSp != sp.jenisSp) {
              return false;
            }
            if (sp.jenisSp != JenisSp.reguler &&
                !(spObatIds?.contains(s.obat.id) ?? false)) {
              return false;
            }
          }
          return true;
        })
        .map((s) => s.obat)
        .toList();
    if (existingLine != null &&
        !allowedObats.any((o) => o.id == existingLine.obat.id)) {
      allowedObats.insert(0, existingLine.obat);
    }
    if (allowedObats.isEmpty) {
      setState(() {
        _error = 'Tidak ada obat yang cocok dengan filter SP.';
      });
      return;
    }

    Obat selectedObat;
    if (existingLine != null) {
      selectedObat = existingLine.obat;
    } else if (fromSpItem != null) {
      final matched = allowedObats
          .cast<Obat?>()
          .firstWhere((o) => o!.id == fromSpItem.obatId, orElse: () => null);
      if (matched == null) {
        setState(() {
          _error =
              'Obat "${fromSpItem.namaObatSnapshot}" dari Surat Pesanan tidak ditemukan pada daftar obat aktif (kemungkinan diarsipkan atau jenis SP berubah). Aktifkan kembali di master obat terlebih dahulu.';
        });
        return;
      }
      selectedObat = matched;
    } else {
      selectedObat = allowedObats.first;
    }
    var currentSpItemId = fromSpItem?.id ?? existingLine?.suratPesananItemId;

    final withSatuan = await widget.obatRepository.getObatWithSatuan(
      selectedObat.id,
    );
    if (!mounted || withSatuan == null) return;
    var satuanList = withSatuan.satuanList;
    SatuanObat selectedSatuan = existingLine?.satuan ??
        (fromSpItem != null
            ? satuanList.firstWhere(
                (s) => s.id == fromSpItem.satuanId,
                orElse: () => satuanList.first,
              )
            : satuanList.firstWhere(
                (s) => s.isSatuanBeliDefault,
                orElse: () => satuanList.first,
              ));

    final initialQtyBeli = existingLine?.qtyBeliInput ??
        (fromSpItem != null
            ? (fromSpItem.sisaBelumDiterimaDasar ~/ selectedSatuan.faktorKeDasar)
                .clamp(1, 999999)
            : 1);
    final initialHarga = existingLine?.hargaBeliSatuan ??
        (selectedObat.hargaBeliReferensi * selectedSatuan.faktorKeDasar);

    final batchCtrl = TextEditingController(
      text: existingLine?.nomorBatch ?? '',
    );
    final edCtrl = TextEditingController(
      text: existingLine?.tanggalEdInput ?? '',
    );
    final qtyBeliCtrl = TextEditingController(text: '$initialQtyBeli');
    final qtyBonusCtrl = TextEditingController(
      text: '${existingLine?.qtyBonusInput ?? 0}',
    );
    final hargaCtrl = TextEditingController(text: '$initialHarga');
    final diskonCtrl = TextEditingController(
      text: '${existingLine?.diskonItem ?? 0}',
    );
    final ppnCtrl = TextEditingController(
      text: '${existingLine?.ppnMasukanItem ?? 0}',
    );
    final noteCtrl = TextEditingController(text: existingLine?.catatan ?? '');
    var konfirmasiEdDekat = existingLine?.konfirmasiEdDekat ?? false;
    String? dlgErr;

    final result = await showDialog<_FakturLineDraft>(
      context: context,
      builder: (ctx) => DialogLifecycleScope(
        onDispose: () {
          batchCtrl.dispose();
          edCtrl.dispose();
          qtyBeliCtrl.dispose();
          qtyBonusCtrl.dispose();
          hargaCtrl.dispose();
          diskonCtrl.dispose();
          ppnCtrl.dispose();
          noteCtrl.dispose();
        },
        child: StatefulBuilder(
          builder: (ctx, setDlgState) {
          int? edDays;
          try {
            if (edCtrl.text.trim().isNotEmpty) {
              final edIso = parseTanggalEd(edCtrl.text.trim());
              final tglTerimaIso = parseTanggalEd(_tanggalTerimaCtrl.text);
              edDays = hitungSisaHariEd(edIso, parseIsoDateUtc(tglTerimaIso));
            }
          } catch (_) {}

          return AlertDialog(
            title: Text(
              editIndex != null ? 'Ubah Item Faktur' : 'Tambah Item Faktur',
            ),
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
                    items: allowedObats
                        .map(
                          (o) => DropdownMenuItem<String>(
                            value: o.id,
                            child: Text(
                              o.isAktif
                                  ? o.namaObat
                                  : '${o.namaObat} [Diarsipkan]',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: fromSpItem != null
                        ? null
                        : (id) async {
                            if (id == null) return;
                            final next = await widget.obatRepository
                                .getObatWithSatuan(id);
                            if (next == null || !ctx.mounted) return;
                            setDlgState(() {
                              if (selectedObat.id != next.obat.id) {
                                currentSpItemId = null;
                              }
                              selectedObat = next.obat;
                              satuanList = next.satuanList;
                              selectedSatuan = satuanList.firstWhere(
                                (s) => s.isSatuanBeliDefault,
                                orElse: () => satuanList.first,
                              );
                              hargaCtrl.text =
                                  '${selectedObat.hargaBeliReferensi * selectedSatuan.faktorKeDasar}';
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
                    decoration: const InputDecoration(labelText: 'Satuan Beli *'),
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
                        hargaCtrl.text =
                            '${selectedObat.hargaBeliReferensi * selectedSatuan.faktorKeDasar}';
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: batchCtrl,
                          decoration: const InputDecoration(
                            labelText: 'No. Batch *',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: edCtrl,
                          readOnly: _photo != null,
                          onTap: _photo == null ? null : () async {
                            final date = await _pickExpiry();
                            if (date != null && ctx.mounted) setDlgState(() => edCtrl.text = date);
                          },
                          onChanged: (_) => setDlgState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'ED (MM/YYYY / ISO) *',
                            hintText: '12/2028',
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (edDays != null && edDays <= 0) ...<Widget>[
                    const SizedBox(height: 8),
                    const InfoBannerBox(
                      isWarning: true,
                      text:
                          'Batch ini sudah kedaluwarsa pada tanggal terima dan akan ditolak saat posting!',
                    ),
                  ] else if (edDays != null && edDays <= 180) ...<Widget>[
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: konfirmasiEdDekat,
                      onChanged: (v) =>
                          setDlgState(() => konfirmasiEdDekat = v ?? false),
                      title: Text(
                        'ED dekat ($edDays hari <= 180 hari): tetap terima *',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: qtyBeliCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Qty Beli',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: qtyBonusCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Qty Bonus',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: hargaCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Harga Beli / Satuan (Rp)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: diskonCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Diskon Item (Rp)',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: ppnCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'PPN Masukan (Rp)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () {
                          try {
                            final qB = int.tryParse(qtyBeliCtrl.text.trim()) ?? 0;
                            final hB = parseRupiahInput(hargaCtrl.text);
                            final dI = parseRupiahInput(diskonCtrl.text);
                            final dpp = (qB * hB) - dI;
                            if (dpp >= 0) {
                              setDlgState(() {
                                ppnCtrl.text =
                                    '${hitungPpnMasukan11Persen(dpp)}';
                              });
                            }
                          } catch (_) {}
                        },
                        child: const Text('11%'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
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
                  try {
                    validateSupplierUntukObat(
                      supplier: _selectedSupplier!,
                      obat: selectedObat,
                    );
                    if (batchCtrl.text.trim().isEmpty) {
                      throw const DomainValidationException(
                        'Nomor batch wajib diisi.',
                      );
                    }
                    parseTanggalEd(edCtrl.text.trim());
                    final rawQtyBeli = qtyBeliCtrl.text.trim();
                    final rawQtyBonus = qtyBonusCtrl.text.trim();
                    final qB = rawQtyBeli.isEmpty
                        ? 0
                        : (int.tryParse(rawQtyBeli) ?? -1);
                    final qBonus = rawQtyBonus.isEmpty
                        ? 0
                        : (int.tryParse(rawQtyBonus) ?? -1);
                    if (qB < 0 || qBonus < 0 || (qB + qBonus <= 0)) {
                      throw const DomainValidationException(
                        'Qty beli + bonus wajib > 0.',
                      );
                    }
                    final hB = parseRupiahInput(
                      hargaCtrl.text,
                      fieldName: 'Harga beli',
                    );
                    final dI = parseRupiahInput(
                      diskonCtrl.text,
                      fieldName: 'Diskon item',
                    );
                    final ppn = parseRupiahInput(
                      ppnCtrl.text,
                      fieldName: 'PPN masukan',
                    );
                    if (dI > qB * hB) {
                      throw const DomainValidationException(
                        'Diskon item melebihi bruto item.',
                      );
                    }
                    SuratPesananItem? resolvedSpItem = fromSpItem;
                    if (resolvedSpItem == null && _selectedSpDetail != null) {
                      final targetSpiId = currentSpItemId;
                      resolvedSpItem = _selectedSpDetail!.items
                          .cast<SuratPesananItem?>()
                          .firstWhere(
                            (spi) =>
                                (targetSpiId != null &&
                                    spi!.id == targetSpiId &&
                                    spi.obatId == selectedObat.id) ||
                                (targetSpiId == null &&
                                    spi!.obatId == selectedObat.id),
                            orElse: () => null,
                          );
                    }
                    if (_selectedSpDetail != null &&
                        _selectedSpDetail!.suratPesanan.jenisSp !=
                            JenisSp.reguler) {
                      if (resolvedSpItem == null) {
                        throw DomainValidationException(
                          'Obat "${selectedObat.namaObat}" tidak tercantum pada Surat Pesanan Terkendali ${_selectedSpDetail!.suratPesanan.nomorSp}.',
                        );
                      }
                      var alreadyInDraftDasar = 0;
                      for (var i = 0; i < _lines.length; i++) {
                        if (i == editIndex) continue;
                        final line = _lines[i];
                        final matchesSpi =
                            line.suratPesananItemId == resolvedSpItem.id ||
                                (line.suratPesananItemId == null &&
                                    line.obat.id == resolvedSpItem.obatId);
                        if (matchesSpi) {
                          alreadyInDraftDasar +=
                              (line.qtyBeliInput + line.qtyBonusInput) *
                                  line.satuan.faktorKeDasar;
                        }
                      }
                      final newLineDasar =
                          (qB + qBonus) * selectedSatuan.faktorKeDasar;
                      final totalSetelah = resolvedSpItem.qtyDiterimaDasar +
                          alreadyInDraftDasar +
                          newLineDasar;
                      if (totalSetelah > resolvedSpItem.qtyPesanDasar) {
                        throw DomainValidationException(
                          'Total penerimaan "${selectedObat.namaObat}" ($totalSetelah ${selectedObat.satuanDasar}) melebihi kuota SP ${_selectedSpDetail!.suratPesanan.nomorSp} (${resolvedSpItem.qtyPesanDasar} ${selectedObat.satuanDasar}).',
                        );
                      }
                    }
                    Navigator.of(ctx).pop(
                      _FakturLineDraft(
                        suratPesananItemId: _selectedSpDetail != null
                            ? resolvedSpItem?.id
                            : null,
                        obat: selectedObat,
                        satuan: selectedSatuan,
                        nomorBatch: batchCtrl.text.trim(),
                        tanggalEdInput: edCtrl.text.trim(),
                        qtyBeliInput: qB,
                        qtyBonusInput: qBonus,
                        hargaBeliSatuan: hB,
                        diskonItem: dI,
                        ppnMasukanItem: ppn,
                        konfirmasiEdDekat: konfirmasiEdDekat,
                        catatan: noteCtrl.text.trim(),
                      ),
                    );
                  } on DomainValidationException catch (e) {
                    setDlgState(() => dlgErr = e.message);
                  }
                },
                child: Text(editIndex != null ? 'Perbarui' : 'Tambahkan'),
              ),
              ],
            );
          },
        ),
      ),
    );

    if (result != null && mounted) {
      setState(() {
        _error = null;
        if (editIndex != null) {
          _lines[editIndex] = result;
        } else {
          _lines.add(result);
        }
      });
    }
  }

  AiDraft? _photo;
  String _printedCount = '';
  String _printedTotal = '';

  Future<void> _readInvoice() async {
    final draft = await (widget.readInvoice?.call() ?? Navigator.push<AiDraft>(
      context, MaterialPageRoute(builder: (_) => const FotoPage(AiDraftKind.faktur, jalur: FotoJalur.faktur))));
    if (draft == null || !mounted) return;
    final header = draft.fields;
    final suppliers = _suppliers.where((s) => s.isAktif &&
        normal(s.namaSupplier) == normal(header['supplierNama'])).toList();
    if (suppliers.length == 1) {
      await _onSelectSupplier(suppliers.single);
      if (!mounted) return;
    }
    setState(() {
      _photo = draft;
      _error = null;
      if (suppliers.length != 1) {
        _selectedSupplier = null;
        _availableSps = [];
      }
      _nomorFakturCtrl.text = header['nomorFaktur'] ?? '';
      _tanggalFakturCtrl.text = header['tanggalFaktur'] ?? '';
      _diskonFakturCtrl.text = header['diskonFaktur'] ?? '0';
      _printedCount = header['jumlahBaris'] ?? '';
      _printedTotal = header['totalFaktur'] ?? '';
      for (final row in draft.items) {
        try {
          final key = productKey(row['nieBpom'], row['kekuatan'], row['bentukSediaan'], row['kemasan']);
          final matches = [
            for (final summary in _obatSummaries)
              if (normal(summary.obat.nieBpom) == normal(row['nieBpom']))
                for (final unit in summary.satuanList)
                  if ((unit.isSatuanBeliDefault || summary.satuanList.length == 1) &&
                      masterKey(summary.obat, unit) == key) (summary.obat, unit),
          ];
          if (matches.length != 1) {
            throw const DomainValidationException('Perlu cek manual. Produk baru harus diverifikasi apoteker di menu Obat dahulu.');
          }
          final (drug, pack) = matches.single;
          regularOnly(drug);
          _lines.add(_FakturLineDraft(obat: drug, satuan: pack,
            nomorBatch: row['nomorBatch'] ?? '', tanggalEdInput: '',
            qtyBeliInput: angkaFoto(row['qtyBeli']), qtyBonusInput: angkaFoto(row['qtyBonus'] ?? '0'),
            hargaBeliSatuan: angkaFoto(row['hargaSatuan']), diskonItem: angkaFoto(row['diskonItem'] ?? '0'),
            ppnMasukanItem: angkaFoto(row['ppnItem'] ?? '0')));
        } on DomainValidationException catch (e) {
          _lines.clear();
          _error = '${e.message} Tambahkan seluruh baris secara manual setelah pemeriksaan.';
          break;
        }
      }
    });
  }

  Future<String?> _pickExpiry() async {
    final now = _now();
    final first = DateTime(now.year, now.month, now.day + 1);
    final day = await showDatePicker(context: context, initialDate: first,
      firstDate: first, lastDate: DateTime(2100), helpText: 'Pilih ED dari kemasan');
    return day == null ? null : formatIsoDate(day);
  }

  Future<AiReview?> _verifyInvoice(AiDraft draft, int discount) async {
    final supplier = _selectedSupplier!;
    final date = parseTanggalEd(_tanggalFakturCtrl.text);
    final count = angkaFoto(_printedCount);
    final total = angkaFoto(_printedTotal);
    checkTotals(_lines.length, _previewCalculation()?.totalFaktur ?? -1, count, total);
    if (count != draft.items.length) {
      throw const DomainValidationException('Jumlah baris foto berbeda. Baca ulang atau gunakan input manual.');
    }
    final values = <String, String>{
      'Pemasok': supplier.namaSupplier, 'Nomor': _nomorFakturCtrl.text.trim(), 'Tanggal': date,
      'Terima': parseTanggalEd(_tanggalTerimaCtrl.text), 'Diskon faktur': '$discount',
      'Jumlah baris': '$count', 'Total cetak': '$total',
    };
    for (final (index, line) in _lines.indexed) {
      final n = index + 1;
      regularOnly(line.obat);
      if (line.tanggalEdInput.isEmpty || parseTanggalEd(line.tanggalEdInput).compareTo(formatIsoDate(_now())) <= 0) {
        throw DomainValidationException('Pilih ED mendatang pada baris $n.');
      }
      values.addAll({
        'Produk $n': masterKey(line.obat, line.satuan),
        'Nama $n': line.obat.namaObat, 'Isi $n': '${line.satuan.faktorKeDasar} ${line.obat.satuanDasar}',
        'Batch $n': line.nomorBatch.trim(), 'ED $n': line.tanggalEdInput,
        'Beli $n': '${line.qtyBeliInput}', 'Bonus $n': '${line.qtyBonusInput}',
        'Harga $n': '${line.hargaBeliSatuan}', 'Diskon $n': '${line.diskonItem}', 'PPN $n': '${line.ppnMasukanItem}',
      });
    }
    if (!mounted) return null;
    final access = await verifyDraft(context, widget.obatRepository.reviewers, values);
    return access == null ? null : AiReview(access, draft, values);
  }

  Future<void> _submit({required bool postNow}) async {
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
      final diskonFaktur = parseRupiahInput(
        _diskonFakturCtrl.text,
        fieldName: 'Diskon faktur',
      );
      int? suhuKulkasSepuluh;
      if (_hasDinginKulkas && _suhuKulkasCtrl.text.trim().isNotEmpty) {
        suhuKulkasSepuluh = parseSuhuPersepuluh(_suhuKulkasCtrl.text);
      }
      int? suhuBekuSepuluh;
      if (_hasBeku && _suhuBekuCtrl.text.trim().isNotEmpty) {
        suhuBekuSepuluh = parseSuhuPersepuluh(_suhuBekuCtrl.text);
      }

      final supplier = _selectedSupplier!;
      final nomor = _nomorFakturCtrl.text.trim();
      final tanggal = parseTanggalEd(_tanggalFakturCtrl.text);
      final lain = await widget.pembelianRepository.tanggalAktif(
          supplier.id, nomor, tanggal, kecuali: _draftId);
      if (!mounted) return;
      if (lain == tanggal) throw const DomainValidationException('Faktur sudah ada.');
      if (lain != null) {
        final cocok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Nomor sama, tanggal berbeda'),
            content: Text('${supplier.namaSupplier} • $nomor pernah dicatat pada $lain. '
                'Pastikan faktur asli bertanggal $tanggal adalah penerimaan berbeda.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Tanggal sudah sesuai')),
            ],
          ),
        );
        if (!mounted) return;
        if (cocok != true) {
          setState(() => _saving = false);
          return;
        }
      }
      final draft = _photo;
      final review = draft == null ? null : await _verifyInvoice(draft, diskonFaktur);
      if (!mounted) return;
      if (draft != null && review == null) {
        setState(() => _saving = false);
        return;
      }
      final saved = await widget.pembelianRepository.saveDraftPembelian(
        tanggalPembanding: lain,
        photoSource: draft,
        review: review,
        id: _draftId,
        nomorFaktur: nomor,
        supplierId: supplier.id,
        suratPesananId: _selectedSpDetail?.suratPesanan.id,
        nomorSpReferensi:
            _selectedSpDetail?.suratPesanan.nomorSp ?? _nomorSpRefCtrl.text,
        tanggalFakturInput: tanggal,
        tanggalTerimaInput: _tanggalTerimaCtrl.text,
        metodePembayaran: _metodePembayaran,
        tanggalJatuhTempoInput: _tanggalJatuhTempoCtrl.text,
        diskonFaktur: diskonFaktur,
        petugasPenerima: _petugasCtrl.text,
        namaApotekerVerifikasi: _apotekerCtrl.text,
        nomorSipaVerifikasi: _sipaCtrl.text,
        suhuTerimaCSepuluh: suhuKulkasSepuluh ?? suhuBekuSepuluh,
        suhuTerimaKulkasCSepuluh: suhuKulkasSepuluh,
        suhuTerimaBekuCSepuluh: suhuBekuSepuluh,
        kondisiCoolboxIcepack: _adaItemCcp ? _kondisiCoolbox : null,
        statusVvm: _adaItemCcp ? _statusVvm : null,
        kondisiVvmKontainer:
            _adaItemCcp ? _kondisiVvmKontainerCtrl.text : null,
        verifikasiFisikSesuai: _verifikasiFisikSesuai,
        catatan: _catatanCtrl.text,
        items: _lines
            .map(
              (l) => PembelianItemInput(
                suratPesananItemId: l.suratPesananItemId,
                obat: l.obat,
                satuan: l.satuan,
                nomorBatch: l.nomorBatch,
                tanggalEdInput: l.tanggalEdInput,
                qtyBeliInput: l.qtyBeliInput,
                qtyBonusInput: l.qtyBonusInput,
                hargaBeliSatuan: l.hargaBeliSatuan,
                diskonItem: l.diskonItem,
                ppnMasukanItem: l.ppnMasukanItem,
                konfirmasiEdDekat: l.konfirmasiEdDekat,
                catatan: l.catatan,
              ),
            )
            .toList(),
      );
      _draftId = saved.pembelian.id;
      _photo = null;
      _savedAnyDraft = true;

      if (postNow) {
        if (!mounted) return;
        final posted = await postInvoice(context, widget.pembelianRepository,
            widget.obatRepository.reviewers, saved.pembelian.id, access: review?.access);
        if (!posted) {
          if (mounted) setState(() => _saving = false);
          return;
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      _onFail(e.message);
    } on BatchStatusException catch (e) {
      _onFail(e.message);
    } catch (e) {
      _onFail('Gagal memproses faktur pembelian: $e');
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

  Widget _bottomActions(BuildContext context) {
    return Material(
      color: AppTheme.surfaceWhite,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
          top: false,
          child: DecoratedBox(
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: AppTheme.borderSubtle)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving ? null : () => _submit(postNow: false),
                      child: const Text('Simpan Draft', textAlign: TextAlign.center),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: AppTheme.submitTeal),
                      onPressed: _saving ? null : () => _submit(postNow: true),
                      child: const Text('Posting ke Stok', textAlign: TextAlign.center),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final supplierWarnings = _selectedSupplier == null
        ? const <String>[]
        : cekPeringatanSupplierPbf(
            supplier: _selectedSupplier!,
            obatList: _lines.map((l) => l.obat).toList(),
          );
    final calc = _previewCalculation();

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
        title: Text(
          _draftId != null ? 'Ubah Draft Faktur PBF' : 'Terima Faktur PBF',
        ),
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
          : _bottomActions(context),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: <Widget>[
                if (_error != null) ...<Widget>[
                  InfoBannerBox(
                    isWarning: true,
                    icon: Icons.error_outline,
                    text: _error!,
                  ),
                  const SizedBox(height: 12),
                ],
                if (_draftId == null && _selectedSpDetail == null && _lines.isEmpty && _photo == null)
                  TextButton(onPressed: _saving ? null : _readInvoice, child: const Text('Isi dari foto faktur')),
                if (_photo case final draft?) ...[
                  const Text(draftLabel),
                  Text('Pemasok terbaca: ${draft.fields['supplierNama'] ?? "perlu cek manual"}. Periksa NIE dan kemasan per baris. Obat terkendali wajib lewat Register NPP.'),
                  for (final (i, row) in draft.items.indexed)
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Baris ${i+1}: ${row.values.join(" · ")}'),
                      if (_lines.length < draft.items.length)
                        TextButton(onPressed: _saving ? null : () async {
                          final saved = await Navigator.push<bool>(context, MaterialPageRoute(
                            builder: (_) => ObatFormScreen(obatRepository: widget.obatRepository, invoiceRow: row)));
                          if (saved == true && mounted) await _initData();
                        }, child: Text('Periksa produk baru baris ${i+1}')),
                    ]),
                  TextFormField(initialValue: _printedCount, onChanged: (v) => _printedCount = v,
                    decoration: const InputDecoration(labelText: 'Jumlah baris tercetak')),
                  TextFormField(initialValue: _printedTotal, onChanged: (v) => _printedTotal = v,
                    decoration: const InputDecoration(labelText: 'Total tercetak (Rp)')),
                  for (final (i, line) in _lines.indexed)
                    TextButton(onPressed: _saving ? null : () async {
                      final date = await _pickExpiry();
                      if (date != null && mounted) setState(() => line.tanggalEdInput = date);
                    }, child: Text('Pilih ED ${i+1} · ${line.obat.namaObat} · ${line.tanggalEdInput}')),
                ],
                for (final w in supplierWarnings) ...<Widget>[
                  InfoBannerBox(
                    isWarning: true,
                    icon: Icons.warning_amber_rounded,
                    text: w,
                  ),
                  const SizedBox(height: 8),
                ],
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
                    final s = supplierOptions.firstWhere((e) => e.id == id);
                    _onSelectSupplier(s);
                  },
                ),
                const SizedBox(height: 12),
                Builder(
                  builder: (_) {
                    final selectedSpId = _selectedSpDetail?.suratPesanan.id;
                    final spStillReceivable = _selectedSpDetail != null &&
                        _selectedSpDetail!.suratPesanan.statusSp.canReceiveFaktur;
                    final validSpId = selectedSpId != null &&
                            _availableSps.any(
                              (s) => s.suratPesanan.id == selectedSpId,
                            )
                        ? selectedSpId
                        : null;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        DropdownButtonFormField<String?>(
                          key: ValueKey<String?>(validSpId),
                          initialValue: validSpId,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText:
                                'Surat Pesanan (Wajib utk NPP/OOT/Prekursor)',
                          ),
                          items: <DropdownMenuItem<String?>>[
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('Tanpa SP (Jalur Cepat SP Reguler)'),
                            ),
                            ..._availableSps.map(
                              (s) => DropdownMenuItem<String?>(
                                value: s.suratPesanan.id,
                                child: Text(
                                  '${s.suratPesanan.nomorSp} (${s.suratPesanan.jenisSp.label} - ${s.suratPesanan.statusSp.label})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                          onChanged: (spId) async {
                            if (spId == null) {
                              setState(() {
                                _selectedSpDetail = null;
                                _nomorSpRefCtrl.clear();
                                _clearLineSpItemLinks();
                              });
                              return;
                            }
                            final d = await widget.pembelianRepository
                                .getSuratPesananDetail(spId);
                            if (!mounted) return;
                            setState(() {
                              _selectedSpDetail = d;
                              _clearLineSpItemLinks();
                              if (d != null) {
                                _nomorSpRefCtrl.text = d.suratPesanan.nomorSp;
                              }
                            });
                          },
                        ),
                        if (_selectedSpDetail != null &&
                            !spStillReceivable) ...<Widget>[
                          const SizedBox(height: 8),
                          InfoBannerBox(
                            isWarning: true,
                            text:
                                'SP ${_selectedSpDetail!.suratPesanan.nomorSp} sudah berstatus ${_selectedSpDetail!.suratPesanan.statusSp.label} dan tidak dapat menerima faktur lagi. Lepas tautan SP untuk melanjutkan.',
                          ),
                          const SizedBox(height: 6),
                          Align(
                            alignment: Alignment.centerRight,
                            child: OutlinedButton.icon(
                              onPressed: () {
                                setState(() {
                                  _selectedSpDetail = null;
                                  _nomorSpRefCtrl.clear();
                                  _clearLineSpItemLinks();
                                });
                              },
                              icon: const Icon(Icons.link_off),
                              label: const Text('Lepas Tautan SP'),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
                if (_selectedSpDetail == null) ...<Widget>[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _nomorSpRefCtrl,
                    decoration: const InputDecoration(
                      labelText: 'No. SP Referensi Reguler (Opsional)',
                      hintText: 'Kosongkan untuk nomor auto SP-REG',
                    ),
                  ),
                ] else ...<Widget>[
                  const SizedBox(height: 10),
                  Card(
                    color: AppTheme.fieldFill,
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Item pada SP ${_selectedSpDetail!.suratPesanan.nomorSp}:',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 6),
                          ..._selectedSpDetail!.items.map(
                            (spItem) => Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      '${spItem.namaObatSnapshot} (sisa ${spItem.sisaBelumDiterimaDasar} unit dasar)',
                                      style: const TextStyle(fontSize: 12.5),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () =>
                                        _openItemDialog(fromSpItem: spItem),
                                    child: const Text('Terima'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (_hasTerkendali && _selectedSpDetail == null) ...<Widget>[
                  const SizedBox(height: 8),
                  const InfoBannerBox(
                    isWarning: true,
                    text:
                        'Item NPP/OOT/Prekursor wajib ditautkan ke Surat Pesanan resmi berstatus Dikirim/Parsial.',
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _nomorFakturCtrl,
                  decoration: const InputDecoration(labelText: 'Nomor Faktur PBF *'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _tanggalFakturCtrl,
                        decoration: InputDecoration(
                          labelText: 'Tgl Faktur *',
                          suffixIcon: IconButton(
                            tooltip: 'Pilih tanggal faktur',
                            onPressed: () => _pickDate(
                              _tanggalFakturCtrl,
                              recalcDue: true,
                            ),
                            icon: const Icon(Icons.calendar_today_outlined),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _tanggalTerimaCtrl,
                        decoration: InputDecoration(
                          labelText: 'Tgl Terima *',
                          suffixIcon: IconButton(
                            tooltip: 'Pilih tanggal terima',
                            onPressed: () => _pickDate(_tanggalTerimaCtrl),
                            icon: const Icon(Icons.calendar_today_outlined),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: MetodePembayaranPembelian.values.map((m) {
                    return ChoiceChip(
                      label: Text(m.label),
                      selected: _metodePembayaran == m,
                      onSelected: (_) {
                        setState(() {
                          _metodePembayaran = m;
                          if (m == MetodePembayaranPembelian.tempo &&
                              _tanggalJatuhTempoCtrl.text.trim().isEmpty) {
                            _recalculateDueDate();
                          }
                        });
                      },
                    );
                  }).toList(),
                ),
                if (_metodePembayaran == MetodePembayaranPembelian.tempo) ...<Widget>[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _tanggalJatuhTempoCtrl,
                    decoration: InputDecoration(
                      labelText: 'Tanggal Jatuh Tempo *',
                      suffixIcon: IconButton(
                        tooltip: 'Pilih tanggal jatuh tempo',
                        onPressed: () => _pickDate(_tanggalJatuhTempoCtrl),
                        icon: const Icon(Icons.calendar_today_outlined),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    const Expanded(
                      child: Text(
                        'Item Faktur & Batch',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.brandBlue,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _openItemDialog(),
                      icon: const Icon(Icons.add),
                      label: const Text('Tambah Item'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_lines.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(14),
                      child: Text(
                        'Belum ada item faktur. Tambahkan item pembelian atau pilih baris dari Surat Pesanan.',
                        style: TextStyle(color: AppTheme.textSecondary),
                      ),
                    ),
                  )
                else
                  ...List<Widget>.generate(_lines.length, (i) {
                    final line = _lines[i];
                    final hppItem = calc != null && i < calc.items.length
                        ? calc.items[i]
                        : null;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        child: ListTile(
                          onTap: () => _openItemDialog(editIndex: i),
                          title: Text(
                            line.obat.namaObat,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            'Batch ${line.nomorBatch} | ED ${line.tanggalEdInput}\n'
                            'Beli ${line.qtyBeliInput}${line.qtyBonusInput > 0 ? ' + Bonus ${line.qtyBonusInput}' : ''} ${line.satuan.namaSatuan} @ ${formatRupiah(line.hargaBeliSatuan)}'
                            '${hppItem != null ? '\nHPP/unit dasar: ${formatRupiah(hppItem.hppSatuanDasar)} | Bersih: ${formatRupiah(hppItem.biayaBersihItem)}' : ''}',
                          ),
                          trailing: IconButton(
                            tooltip: 'Hapus item',
                            onPressed: () => setState(() => _lines.removeAt(i)),
                            icon: const Icon(
                              Icons.delete_outline,
                              color: AppTheme.dangerRed,
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _diskonFakturCtrl,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Diskon Faktur (Rp)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _petugasCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Petugas Penerima',
                        ),
                      ),
                    ),
                  ],
                ),
                if (calc != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Card(
                    color: AppTheme.fieldFill,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text('Subtotal Bruto: ${formatRupiah(calc.subtotalBruto)}'),
                          if (calc.totalDiskonItem > 0)
                            Text('Diskon Item: -${formatRupiah(calc.totalDiskonItem)}'),
                          if (calc.totalPpnMasukan > 0)
                            Text('PPN Masukan (masuk HPP Non-PKP): +${formatRupiah(calc.totalPpnMasukan)}'),
                          if (calc.diskonFaktur > 0)
                            Text('Diskon Faktur: -${formatRupiah(calc.diskonFaktur)}'),
                          Text(
                            'Total Faktur: ${formatRupiah(calc.totalFaktur)}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: AppTheme.brandBlue,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (_hasNpp) ...<Widget>[
                  const SizedBox(height: 14),
                  const InfoBannerBox(
                    isWarning: true,
                    icon: Icons.gpp_maybe_outlined,
                    text:
                        'Verifikasi APJ Wajib untuk Penerimaan NPP (Narkotika/Psikotropika).',
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          controller: _apotekerCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Nama Apoteker Verifikator *',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _sipaCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Nomor SIPA *',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (_adaItemCcp) ...<Widget>[
                  const SizedBox(height: 14),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const Text(
                            'Verifikasi Rantai Dingin (Cold Chain / CDOB)',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0369A1),
                            ),
                          ),
                          if (_hasDinginKulkas) ...<Widget>[
                            const SizedBox(height: 8),
                            TextField(
                              controller: _suhuKulkasCtrl,
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Suhu Zona Kulkas 2–8 °C *',
                                hintText: '4,5',
                              ),
                            ),
                          ],
                          if (_hasBeku) ...<Widget>[
                            const SizedBox(height: 8),
                            TextField(
                              controller: _suhuBekuCtrl,
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                labelText:
                                    'Suhu Zona Beku -25 s.d. -15 °C *',
                                hintText: '-18,0',
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          const Text('Kondisi Coolbox / Ice Pack *'),
                          Wrap(
                            spacing: 8,
                            children: KondisiCoolbox.values.map((k) {
                              return ChoiceChip(
                                label: Text(k.label),
                                selected: _kondisiCoolbox == k,
                                onSelected: (_) =>
                                    setState(() => _kondisiCoolbox = k),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 8),
                          const Text('Status VVM (Opsional)'),
                          Wrap(
                            spacing: 8,
                            children: StatusVvm.values.map((v) {
                              return ChoiceChip(
                                label: Text(v.dbValue),
                                selected: _statusVvm == v,
                                onSelected: (_) => setState(() {
                                  _statusVvm = _statusVvm == v ? null : v;
                                }),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _kondisiVvmKontainerCtrl,
                            decoration: const InputDecoration(
                              labelText:
                                  'Catatan VVM / Kontainer / Logger (Opsional)',
                              hintText: 'Mis. Segel coolbox utuh, logger OK',
                            ),
                          ),
                          if (_statusVvm != null && _statusVvm!.isRejected)
                            const Padding(
                              padding: EdgeInsets.only(top: 8),
                              child: InfoBannerBox(
                                isWarning: true,
                                text:
                                    'VVM C/D: paparan panas melewati batas — posting ke stok aktif ditolak. Tolak/kembalikan barang ke kurir PBF atau alihkan ke karantina deviasi terpisah.',
                              ),
                            ),
                          Builder(
                            builder: (_) {
                              var suhuAbnormal = false;
                              try {
                                final sKulkas = _hasDinginKulkas &&
                                        _suhuKulkasCtrl.text.trim().isNotEmpty
                                    ? parseSuhuPersepuluh(_suhuKulkasCtrl.text)
                                    : null;
                                final sBeku = _hasBeku &&
                                        _suhuBekuCtrl.text.trim().isNotEmpty
                                    ? parseSuhuPersepuluh(_suhuBekuCtrl.text)
                                    : null;
                                suhuAbnormal = isSuhuCcpZonaDiLuarRentang(
                                  suhuKulkasSepuluh: sKulkas,
                                  suhuBekuSepuluh: sBeku,
                                  hasDinginKulkas: _hasDinginKulkas,
                                  hasBeku: _hasBeku,
                                );
                              } catch (_) {}
                              final isDeviasi = suhuAbnormal ||
                                  _kondisiCoolbox == KondisiCoolbox.bermasalah;
                              if (!isDeviasi) return const SizedBox.shrink();
                              return const Padding(
                                padding: EdgeInsets.only(top: 8),
                                child: InfoBannerBox(
                                  isWarning: true,
                                  text:
                                      'Deviasi Cold Chain (suhu zona luar rentang normal atau coolbox/ice pack bermasalah): posting ke stok aktif ditolak. Tolak/kembalikan ke kurir PBF atau alihkan ke karantina deviasi terpisah.',
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(
                  controller: _catatanCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Catatan Penerimaan (Opsional)',
                  ),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _verifikasiFisikSesuai,
                  onChanged: (v) =>
                      setState(() => _verifikasiFisikSesuai = v ?? false),
                  title: const Text(
                    'Fisik kemasan utuh, segel baik, & sesuai faktur/SP *',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
      ),
    );
  }
}

class _FakturLineDraft {
  _FakturLineDraft({
    this.suratPesananItemId,
    required this.obat,
    required this.satuan,
    required this.nomorBatch,
    required this.tanggalEdInput,
    required this.qtyBeliInput,
    this.qtyBonusInput = 0,
    required this.hargaBeliSatuan,
    this.diskonItem = 0,
    this.ppnMasukanItem = 0,
    this.konfirmasiEdDekat = false,
    this.catatan,
  });

  final String? suratPesananItemId;
  final Obat obat;
  final SatuanObat satuan;
  final String nomorBatch;
  String tanggalEdInput;
  final int qtyBeliInput;
  final int qtyBonusInput;
  final int hargaBeliSatuan;
  final int diskonItem;
  final int ppnMasukanItem;
  final bool konfirmasiEdDekat;
  final String? catatan;
}
