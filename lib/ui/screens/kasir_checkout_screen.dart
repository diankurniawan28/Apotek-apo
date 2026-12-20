import 'package:material_ui/material_ui.dart';

import '../../data/repositories/pengaturan_repository.dart';
import '../../data/repositories/resep_repository.dart';
import '../../data/repositories/transaksi_repository.dart';
import '../../domain/enums/kasir_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/pengaturan_apotek.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/models/resep.dart';
import '../../domain/models/shift_kasir.dart';
import '../../domain/models/transaksi.dart';
import '../../domain/utils/kepatuhan_evaluator.dart';
import '../../domain/utils/pembayaran_calculator.dart';
import '../../domain/utils/rupiah.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../../services/document_printer_service.dart';
import '../../services/thermal_printer_service.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';
import '../widgets/kasir_action_bar.dart';
import 'resep/konfirmasi_identitas.dart';
import 'transaksi_sukses_screen.dart';

class KasirCheckoutScreen extends StatefulWidget {
  const KasirCheckoutScreen({
    super.key,
    required this.items,
    required this.evaluasi,
    required this.pengaturan,
    required this.transaksiRepository,
    required this.pengaturanRepository,
    required this.thermalPrinterService,
    this.documentPrinterService,
    this.resepDetail,
    this.resepRepository,
    this.activeShift,
    this.activePetugas,
    this.clock,
  });

  final List<CartItemRequest> items;
  final EvaluasiKepatuhan evaluasi;
  final PengaturanApotek pengaturan;
  final TransaksiRepository transaksiRepository;
  final PengaturanRepository pengaturanRepository;
  final ThermalPrinterService thermalPrinterService;
  final DocumentPrinterService? documentPrinterService;
  final ResepDetail? resepDetail;
  final ResepRepository? resepRepository;
  final ShiftKasir? activeShift;
  final Pengguna? activePetugas;
  final DateTime Function()? clock;

  @override
  State<KasirCheckoutScreen> createState() => _KasirCheckoutScreenState();
}

class _KasirCheckoutScreenState extends State<KasirCheckoutScreen> {
  final _scrollController = ScrollController();

  late final TextEditingController _diskonNotaController;
  late final TextEditingController _tuslahController;
  late final TextEditingController _nominalDiterimaController;
  late final TextEditingController _refBayarController;
  late final TextEditingController _kasirController;
  late final TextEditingController _catatanController;

  late final TextEditingController _noResepController;
  late final TextEditingController _tanggalResepController;
  late final TextEditingController _namaDokterController;
  late final TextEditingController _sipDokterController;
  late final TextEditingController _dokterKontakController;
  late final TextEditingController _namaPasienController;
  late final TextEditingController _pasienIdentitasRingkasController;
  late final TextEditingController _alamatPasienController;
  late final TextEditingController _noHpPasienController;
  late final TextEditingController _usiaPasienController;
  late final TextEditingController _noIdentitasController;
  late final TextEditingController _verifikasiIdentitas18Controller;
  late final TextEditingController _catatanPenyerahanController;

  MetodeBayar _metodeBayar = MetodeBayar.tunai;
  bool _verifikasiResepAsli = false;
  bool _konfirmasiUsia18Wajar = false;
  bool _konfirmasiEdukasiOwa = false;
  bool _konfirmasiCekLasa = false;
  bool _itemJumlahSesuaiResep = false;
  bool _isSaving = false;
  bool _memeriksa = false;
  bool _transactionCommitted = false;
  String? _errorMessage;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  List<int> get _subtotalItems => widget.items
      .map((i) => (i.qtyInput * i.satuan.hargaJual) - i.diskonItem)
      .toList();

  @override
  void initState() {
    super.initState();
    final resep = widget.resepDetail?.resep;
    _diskonNotaController = TextEditingController(text: '0');
    _tuslahController = TextEditingController(
      text: '${resep?.tuslahEmbalase ?? 0}',
    );
    _refBayarController = TextEditingController();
    _kasirController = TextEditingController(
      text: widget.activePetugas?.nama ?? widget.pengaturan.namaKasirDefault,
    );
    _catatanController = TextEditingController();

    _noResepController = TextEditingController(text: resep?.nomorResep ?? '');
    _tanggalResepController = TextEditingController(
      text: resep?.tanggalResep ?? '',
    );
    _namaDokterController = TextEditingController(text: resep?.namaDokter ?? '');
    _sipDokterController = TextEditingController(text: resep?.sipDokter ?? '');
    _dokterKontakController = TextEditingController(
      text: resep?.telpDokter ?? resep?.alamatDokter ?? '',
    );
    _namaPasienController = TextEditingController(text: resep?.namaPasien ?? '');
    _pasienIdentitasRingkasController = TextEditingController(
      text: resep != null
          ? <String>[
              if (resep.usiaTahun != null) '${resep.usiaTahun} th',
              if ((resep.jenisKelamin ?? '').isNotEmpty) resep.jenisKelamin!,
              if (resep.beratBadanGram != null) '${resep.beratBadanGram} g',
            ].join(' / ')
          : '',
    );
    _alamatPasienController = TextEditingController(
      text: resep?.alamatPasien ?? '',
    );
    _noHpPasienController = TextEditingController(
      text: resep?.noHpPasien ?? '',
    );
    _usiaPasienController = TextEditingController(
      text: resep?.usiaTahun != null ? '${resep!.usiaTahun} th' : '',
    );
    _noIdentitasController = TextEditingController();
    _verifikasiIdentitas18Controller = TextEditingController();
    // Penanda bukti RSP tidak boleh ikut terkirim sebagai catatan penyerahan.
    _catatanPenyerahanController = TextEditingController(
      text: (resep?.catatan ?? '').contains('[RSP tercatat')
          ? ''
          : resep?.catatan ?? '',
    );

    if (resep != null) {
      _verifikasiResepAsli = resep.resepAsliTersimpan;
    }

    final bill = _computeBillSummary();
    _nominalDiterimaController =
        TextEditingController(text: '${bill?.totalBayar ?? 0}');
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _diskonNotaController.dispose();
    _tuslahController.dispose();
    _nominalDiterimaController.dispose();
    _refBayarController.dispose();
    _kasirController.dispose();
    _catatanController.dispose();
    _noResepController.dispose();
    _tanggalResepController.dispose();
    _namaDokterController.dispose();
    _sipDokterController.dispose();
    _dokterKontakController.dispose();
    _namaPasienController.dispose();
    _pasienIdentitasRingkasController.dispose();
    _alamatPasienController.dispose();
    _noHpPasienController.dispose();
    _usiaPasienController.dispose();
    _noIdentitasController.dispose();
    _verifikasiIdentitas18Controller.dispose();
    _catatanPenyerahanController.dispose();
    super.dispose();
  }

  /// Menghitung ringkasan tagihan independen dari parsing input nominal diterima.
  RingkasanPembayaran? _computeBillSummary() {
    try {
      final diskon = parseRupiahInput(
        _diskonNotaController.text,
        fieldName: 'Diskon nota',
      );
      final tuslah = parseRupiahInput(
        _tuslahController.text,
        fieldName: 'Tuslah/embalase',
      );
      final subtotal = _subtotalItems.fold<int>(0, (s, v) => s + v);
      if (diskon > subtotal) return null;
      final sebelumBulat = subtotal - diskon + tuslah;
      final pembulatan = hitungPembulatanTunai(
        totalSebelumBulat: sebelumBulat,
        metodeBayar: _metodeBayar,
        kelipatan: widget.pengaturan.pembulatanTunaiKelipatan,
      );
      final totalBayar = sebelumBulat + pembulatan;
      return RingkasanPembayaran(
        subtotal: subtotal,
        diskonNota: diskon,
        pajakNominal: 0,
        tuslahEmbalase: tuslah,
        pembulatanNominal: pembulatan,
        totalBayar: totalBayar,
        nominalDiterima: totalBayar,
        kembalian: 0,
      );
    } catch (_) {
      return null;
    }
  }

  int? _tryParseCashReceived({required int totalBayar}) {
    final raw = _nominalDiterimaController.text.trim();
    if (raw.isEmpty) {
      return totalBayar == 0 ? 0 : null;
    }
    try {
      return parseRupiahInput(
        raw,
        fieldName: 'Nominal diterima',
        allowEmptyAsZero: totalBayar == 0,
      );
    } catch (_) {
      return null;
    }
  }

  void _setCashNominal(int amount) {
    setState(() {
      _nominalDiterimaController.text = '$amount';
    });
  }

  Future<void> _pickTanggalResep() async {
    final now = _now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year, now.month, now.day),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _tanggalResepController.text = formatIsoDate(picked);
    });
  }

  Future<void> _simpanTransaksi() async {
    if (_memeriksa || _isSaving || _transactionCommitted) return;
    _memeriksa = true;
    FocusScope.of(context).unfocus();
    setState(() => _errorMessage = null);
    try {
      final diskonNota = parseRupiahInput(
        _diskonNotaController.text,
        fieldName: 'Diskon nota',
      );
      final tuslahEmbalase = parseRupiahInput(
        _tuslahController.text,
        fieldName: 'Tuslah/embalase',
      );
      final bill = _computeBillSummary();
      if (bill == null) {
        throw const DomainValidationException('Periksa kembali tagihan.');
      }
      final totalBayarExpected = bill.totalBayar;
      final int? nominalDiterima = _metodeBayar == MetodeBayar.tunai
          ? parseRupiahInput(
              _nominalDiterimaController.text,
              fieldName: 'Nominal diterima',
              allowEmptyAsZero: totalBayarExpected == 0,
            )
          : null;

      final ev = widget.evaluasi;
      final resep = widget.resepDetail?.resep;
      if (resep != null) {
        if (_noResepController.text.trim().isEmpty) {
          throw const DomainValidationException('Nomor resep wajib diisi.');
        }
        if (_noResepController.text.trim() != resep.nomorResep) {
          throw const DomainValidationException('Nomor tidak cocok dengan resep terskrin.');
        }
        if (!_itemJumlahSesuaiResep) {
          throw const DomainValidationException('Konfirmasi kesesuaian obat dan jumlah dengan resep.');
        }
      }
      final infoInput = InfoFarmasiInput(
        noResep: ev.requiresResep || resep != null ? _noResepController.text : null,
        tanggalResep: ev.requiresResep ? _tanggalResepController.text : null,
        namaDokter: ev.requiresResep ? _namaDokterController.text : null,
        sipDokter: ev.requiresResep ? _sipDokterController.text : null,
        dokterKontak: ev.requiresResep ? _dokterKontakController.text : null,
        namaPasien: _namaPasienController.text,
        pasienIdentitasRingkas: _pasienIdentitasRingkasController.text,
        alamatPasien: _alamatPasienController.text,
        noHpPasien: _noHpPasienController.text,
        usiaPasien: _usiaPasienController.text,
        noIdentitasPembeli: _noIdentitasController.text,
        verifikasiIdentitas18: ev.requiresPrekursorOotBtCheck
            ? _verifikasiIdentitas18Controller.text
            : null,
        verifikasiResepAsli: ev.requiresResep && _verifikasiResepAsli,
        konfirmasiUsia18Wajar:
            ev.requiresPrekursorOotBtCheck && _konfirmasiUsia18Wajar,
        konfirmasiEdukasiOwa: ev.requiresOwaCheck && _konfirmasiEdukasiOwa,
        konfirmasiCekLasa: ev.hasLasa && _konfirmasiCekLasa,
        catatanPenyerahan: _catatanPenyerahanController.text,
        itemJumlahSesuaiResep: _itemJumlahSesuaiResep,
      );

      if (resep != null) {
        final repo = widget.resepRepository;
        if (repo == null) {
          throw const DomainValidationException('Tidak dapat memeriksa resep senama.');
        }
        final jumlah = await repo.jumlahSenama(resep);
        if (!mounted || !await konfirmasiIdentitas(context, resep, jumlah)) return;
        if (!mounted) return;
      }
      setState(() => _isSaving = true);
      final detail = await widget.transaksiRepository.simpanPenjualan(
        items: widget.items,
        totalDisetujui: totalBayarExpected,
        infoFarmasi: infoInput,
        metodeBayar: _metodeBayar,
        diskonNota: diskonNota,
        tuslahEmbalase: tuslahEmbalase,
        nominalDiterima: nominalDiterima,
        referensiPembayaran: _refBayarController.text,
        namaKasir: _kasirController.text,
        catatan: _catatanController.text,
        shiftId: widget.activeShift?.id,
        petugasId: widget.activePetugas?.id,
        resepId: widget.resepDetail?.resep.id,
      );
      _transactionCommitted = true;
      PengaturanApotek latestPengaturan = widget.pengaturan;
      try {
        latestPengaturan = await widget.pengaturanRepository.getPengaturan();
      } catch (_) {
        // Fallback ke pengaturan awal bila baca ulang gagal setelah transaksi commit.
      }
      if (!mounted) return;

      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => TransaksiSuksesScreen(
            detail: detail,
            pengaturan: latestPengaturan,
            thermalPrinterService: widget.thermalPrinterService,
            documentPrinterService: widget.documentPrinterService,
          ),
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on DomainValidationException catch (e) {
      _handleError(e.message);
    } on InsufficientStockException catch (e) {
      _handleError(e.message);
    } catch (e) {
      _handleError('Gagal menyimpan transaksi: $e');
    } finally {
      _memeriksa = false;
    }
  }

  void _handleError(String message) {
    if (!mounted) return;
    setState(() {
      _errorMessage = message;
      _isSaving = false;
    });
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bill = _computeBillSummary();
    final totalBayar = bill?.totalBayar ?? 0;
    final parsedCash = bill != null && _metodeBayar == MetodeBayar.tunai
        ? _tryParseCashReceived(totalBayar: totalBayar)
        : null;
    final kembalian = parsedCash != null && parsedCash >= totalBayar
        ? parsedCash - totalBayar
        : null;
    final ev = widget.evaluasi;
    final perluPemeriksaan = widget.resepDetail != null || ev.requiresResep ||
        ev.requiresOwaCheck ||
        ev.requiresPrekursorOotBtCheck ||
        ev.hasLasa ||
        ev.hasColdChain;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_isSaving) {
          Navigator.of(context).pop(_transactionCommitted);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Bayar'),
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: _isSaving
                ? null
                : () => Navigator.of(context).pop(_transactionCommitted),
          ),
        ),
        body: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (_errorMessage != null) ...<Widget>[
                      InfoBannerBox(
                        text: _errorMessage!,
                        isWarning: true,
                        icon: Icons.error_outline,
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (perluPemeriksaan) ...[
                      _buildComplianceSection(ev),
                      const SizedBox(height: 14),
                    ],
                    _buildPaymentSection(bill, parsedCash),
                    const SizedBox(height: 14),
                    _buildItemsSummaryCard(),
                  ],
                ),
              ),
            ),
            KasirActionBar(
              caption: 'Total bayar',
              amount: bill == null ? null : formatRupiah(totalBayar),
              detail: kembalian == null ? null : 'Kembalian ${formatRupiah(kembalian)}',
              action: 'Bayar & Simpan',
              actionKey: const ValueKey<String>('bayar_simpan'),
              isSaving: _isSaving,
              onPressed: _simpanTransaksi,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildItemsSummaryCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Ringkasan Item',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.brandBlue,
              ),
            ),
            const SizedBox(height: 8),
            ...widget.items.map((item) {
              final obat = item.obat;
              final kekuatanBentuk = <String>[
                if ((obat.kekuatan ?? '').isNotEmpty) obat.kekuatan!,
                if ((obat.bentukSediaan ?? '').isNotEmpty) obat.bentukSediaan!,
              ].join(' ');
              final sub =
                  (item.qtyInput * item.satuan.hargaJual) - item.diskonItem;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Wrap(
                            spacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              Text(
                                obat.namaObat,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (obat.isLasa)
                                const StatusPill(
                                  text: 'LASA',
                                  color: Color(0xFFB45309),
                                ),
                            ],
                          ),
                          if (kekuatanBentuk.isNotEmpty)
                            Text(
                              kekuatanBentuk,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: obat.isLasa
                                    ? FontWeight.w800
                                    : FontWeight.w400,
                                color: obat.isLasa
                                    ? const Color(0xFFB45309)
                                    : AppTheme.textSecondary,
                              ),
                            ),
                          Text(
                            '${item.qtyInput} ${item.satuan.namaSatuan} x ${formatRupiah(item.satuan.hargaJual)}${item.diskonItem > 0 ? ' (Diskon -${formatRupiah(item.diskonItem)})' : ''}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      formatRupiah(sub),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildComplianceSection(EvaluasiKepatuhan ev) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Expanded(
                  child: Text(
                    'Kepatuhan Penyerahan Farmasi',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.brandBlue,
                    ),
                  ),
                ),
                StatusPill(
                  text: ev.kategori.label,
                  color: const Color(0xFF1E40AF),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (ev.hasColdChain) ...<Widget>[
              const InfoBannerBox(
                icon: Icons.ac_unit,
                text:
                    'RANTAI DINGIN (2-8 C / BEKU): Ambil dari kulkas sesaat sebelum diserahkan; tawarkan ice pack bila perlu; edukasi simpan di kulkas, jangan dibekukan untuk 2-8 C.',
              ),
              const SizedBox(height: 10),
            ],
            if (ev.owaTanpaBatas.isNotEmpty) ...<Widget>[
              InfoBannerBox(
                isWarning: true,
                icon: Icons.warning_amber_rounded,
                text:
                    'Batas maksimal OWA belum diisi di Master Obat (${ev.owaTanpaBatas.map((o) => o.namaObat).join(', ')}) — penyerahan tanpa resep dinonaktifkan. Hanya dapat diproses dengan resep dokter lengkap sampai batas OWA dilengkapi.',
              ),
              const SizedBox(height: 10),
            ],
            if (ev.owaMelebihiBatas.isNotEmpty) ...<Widget>[
              InfoBannerBox(
                isWarning: true,
                icon: Icons.warning_amber_rounded,
                text:
                    'Total qty ${ev.owaMelebihiBatas.map((o) => '${o.obat.namaObat} (${o.totalQtyDasar} > batas ${o.batasMaksOwa})').join(', ')} melebihi batas OWA. Penyerahan wajib menggunakan resep dokter.',
              ),
              const SizedBox(height: 10),
            ],
            if (widget.resepDetail == null && !ev.requiresResep &&
                !ev.requiresPrekursorOotBtCheck &&
                !ev.requiresOwaCheck)
              const InfoBannerBox(
                text:
                    'Kategori Reguler / Obat Bebas: tidak memerlukan formulir kepatuhan tambahan.',
              ),
            if (ev.requiresResep) ...<Widget>[
              InfoBannerBox(
                isWarning: true,
                icon: ev.requiresNppOotKerasCheck
                    ? Icons.gpp_maybe_outlined
                    : Icons.medical_information_outlined,
                text: ev.requiresNppOotKerasCheck
                    ? 'Wajib resep asli lengkap (NPP / OOT Golongan Keras): nomor/kode arsip resep, tanggal resep, nama & SIP dokter, nama & alamat pasien, serta skrining resep oleh Apoteker.'
                    : (ev.owaTanpaBatas.isNotEmpty
                        ? 'OWA tanpa batas maksimal di Master Obat wajib resep dokter lengkap (nomor resep, tanggal resep, nama & SIP dokter, nama pasien, skrining kesesuaian, & verifikasi resep asli).'
                        : (ev.owaMelebihiBatas.isNotEmpty
                            ? 'OWA melebihi batas wajib resep dokter lengkap (nomor resep, tanggal resep, nama & SIP dokter, nama pasien, skrining kesesuaian, & verifikasi resep asli).'
                            : 'Penjualan Obat Keras / Prekursor Keras wajib atas resep dokter lengkap (hard-block tanpa resep sesuai PerBPOM 5/2026).')),
              ),
              const SizedBox(height: 10),
            ],
            if (ev.requiresResep || widget.resepDetail != null)
              TextField(
                key: const ValueKey('nomor-resep'),
                controller: _noResepController,
                decoration: const InputDecoration(
                  labelText: 'Nomor / Kode Arsip Resep *',
                ),
              ),
            if (ev.requiresResep) ...<Widget>[
              const SizedBox(height: 10),
              TextField(
                readOnly: widget.resepDetail != null,
                controller: _tanggalResepController,
                decoration: InputDecoration(
                  labelText: 'Tanggal Resep (YYYY-MM-DD) *',
                  suffixIcon: IconButton(
                    tooltip: 'Pilih tanggal resep',
                    onPressed: widget.resepDetail == null ? _pickTanggalResep : null,
                    icon: const Icon(Icons.calendar_today_outlined),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      readOnly: widget.resepDetail != null,
                      controller: _namaDokterController,
                      decoration: const InputDecoration(
                        labelText: 'Nama Dokter *',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      readOnly: widget.resepDetail != null,
                      controller: _sipDokterController,
                      decoration: const InputDecoration(
                        labelText: 'Nomor SIP Dokter *',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                readOnly: widget.resepDetail != null,
                controller: _dokterKontakController,
                decoration: const InputDecoration(
                  labelText: 'Alamat / Telepon Dokter (Opsional)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                readOnly: widget.resepDetail != null,
                controller: _namaPasienController,
                decoration: const InputDecoration(labelText: 'Nama Pasien *'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _pasienIdentitasRingkasController,
                decoration: const InputDecoration(
                  labelText: 'Identitas Ringkas Pasien: Umur/JK/BB (Opsional)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                readOnly: widget.resepDetail != null,
                controller: _alamatPasienController,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: ev.requiresNppOotKerasCheck
                      ? 'Alamat Pasien *'
                      : 'Alamat Pasien (Opsional)',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      readOnly: widget.resepDetail != null,
                      controller: _noHpPasienController,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'No. HP (Opsional)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      readOnly: widget.resepDetail != null,
                      controller: _usiaPasienController,
                      decoration: const InputDecoration(
                        labelText: 'Usia (Opsional)',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
            ],
            if (ev.requiresResep || widget.resepDetail != null)
              CheckboxListTile(
                key: const ValueKey('konfirmasi-resep'),
                contentPadding: EdgeInsets.zero,
                value: _itemJumlahSesuaiResep,
                onChanged: (v) =>
                    setState(() => _itemJumlahSesuaiResep = v ?? false),
                title: const Text(
                  'Skrining kelengkapan resep & kesesuaian obat, kekuatan, dosis, serta jumlah *',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (ev.requiresResep)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _verifikasiResepAsli,
                onChanged: (v) =>
                    setState(() => _verifikasiResepAsli = v ?? false),
                title: const Text(
                  'Resep asli diterima & diverifikasi Apoteker *',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
            if (ev.requiresPrekursorOotBtCheck) ...<Widget>[
              if (ev.requiresResep) const Divider(height: 20),
              const InfoBannerBox(
                isWarning: true,
                icon: Icons.warning_amber_rounded,
                text:
                    'Prekursor / OOT Bebas Terbatas (PerBPOM 5/2026 butir 4.48): wajib verifikasi bukti identitas pembeli usia >= 18 tahun dan kewajaran jumlah terapi.',
              ),
              if (!ev.requiresResep) ...<Widget>[
                const SizedBox(height: 10),
                TextField(
                  readOnly: widget.resepDetail != null,
                  controller: _namaPasienController,
                  decoration: const InputDecoration(
                    labelText: 'Nama Pembeli / Pasien *',
                  ),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: _verifikasiIdentitas18Controller,
                decoration: const InputDecoration(
                  labelText: 'Verifikasi Identitas Pembeli >= 18 th (KTP/SIM) *',
                  hintText: 'Contoh: KTP diperiksa, usia >= 18 th',
                ),
              ),
              if (!ev.requiresResep) ...<Widget>[
                const SizedBox(height: 10),
                TextField(
                  controller: _noIdentitasController,
                  decoration: const InputDecoration(
                    labelText: 'Referensi No. Identitas Ringkas (Opsional)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  readOnly: widget.resepDetail != null,
                  controller: _alamatPasienController,
                  decoration: const InputDecoration(
                    labelText: 'Alamat (Opsional)',
                  ),
                ),
              ],
              const SizedBox(height: 6),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _konfirmasiUsia18Wajar,
                onChanged: (v) =>
                    setState(() => _konfirmasiUsia18Wajar = v ?? false),
                title: const Text(
                  'Usia >= 18 tahun (bukti identitas dicek) & jumlah terapi wajar *',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
            if (ev.requiresOwaCheck) ...<Widget>[
              if (ev.requiresResep || ev.requiresPrekursorOotBtCheck)
                const Divider(height: 20),
              const InfoBannerBox(
                text:
                    'Obat Wajib Apotek (OWA): catat nama pasien dan berikan edukasi/konseling.',
              ),
              if (!ev.requiresResep && !ev.requiresPrekursorOotBtCheck) ...<Widget>[
                const SizedBox(height: 10),
                TextField(
                  readOnly: widget.resepDetail != null,
                  controller: _namaPasienController,
                  decoration: const InputDecoration(labelText: 'Nama Pasien *'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        readOnly: widget.resepDetail != null,
                        controller: _usiaPasienController,
                        decoration: const InputDecoration(
                          labelText: 'Usia (Opsional)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        readOnly: widget.resepDetail != null,
                        controller: _alamatPasienController,
                        decoration: const InputDecoration(
                          labelText: 'Alamat (Opsional)',
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _konfirmasiEdukasiOwa,
                onChanged: (v) =>
                    setState(() => _konfirmasiEdukasiOwa = v ?? false),
                title: const Text(
                  'Edukasi/konseling OWA diberikan: dosis, aturan pakai, efek samping *',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
            if (ev.requiresResep ||
                ev.requiresPrekursorOotBtCheck ||
                ev.requiresOwaCheck) ...<Widget>[
              const SizedBox(height: 6),
              TextField(
                controller: _catatanPenyerahanController,
                decoration: const InputDecoration(
                  labelText: 'Catatan Penyerahan / KIE (Opsional)',
                ),
              ),
            ],
            if (ev.hasLasa) ...<Widget>[
              const SizedBox(height: 10),
              InfoBannerBox(
                isWarning: true,
                icon: Icons.compare_arrows,
                text:
                    'Item LASA (${ev.lasaObatNames.join(', ')}): periksa kembali nama obat, kekuatan, dan bentuk sediaan sebelum diserahkan.',
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _konfirmasiCekLasa,
                onChanged: (v) =>
                    setState(() => _konfirmasiCekLasa = v ?? false),
                title: const Text(
                  'Cek ganda nama, kekuatan, dan bentuk sediaan *',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPaymentSection(RingkasanPembayaran? bill, int? parsedCash) {
    final totalBayar = bill?.totalBayar ?? 0;
    final shortfall = parsedCash != null && parsedCash < totalBayar
        ? totalBayar - parsedCash
        : 0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Pembayaran',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.brandBlue,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Cara bayar',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: MetodeBayar.values.map((m) {
                return ChoiceChip(
                  label: Text(m.label),
                  selected: _metodeBayar == m,
                  onSelected: (_) {
                    setState(() {
                      _metodeBayar = m;
                      final next = _computeBillSummary();
                      if (m == MetodeBayar.tunai && next != null) {
                        _nominalDiterimaController.text = '${next.totalBayar}';
                      }
                    });
                  },
                );
              }).toList(),
            ),
            if (bill == null) ...[
              const SizedBox(height: 12),
              const InfoBannerBox(
                isWarning: true,
                text: 'Periksa nilai di Rincian dan catatan nota.',
              ),
            ],
            const SizedBox(height: 12),
            if (bill != null && bill.pembulatanNominal != 0) ...[
              _PayRow(
                'Pembulatan tunai',
                '${bill.pembulatanNominal > 0 ? '+' : '-'}${formatRupiah(bill.pembulatanNominal.abs())}',
              ),
              const SizedBox(height: 12),
            ],
            if (_metodeBayar == MetodeBayar.tunai) ...<Widget>[
              TextField(
                controller: _nominalDiterimaController,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Nominal Diterima *',
                  prefixText: 'Rp ',
                ),
              ),
              if (bill != null && (parsedCash == null || shortfall > 0)) ...[
                const SizedBox(height: 10),
                InfoBannerBox(
                  isWarning: true,
                  text: parsedCash == null
                      ? 'Masukkan uang diterima dalam bilangan bulat Rupiah.'
                      : 'Nominal diterima kurang ${formatRupiah(shortfall)} dari total bayar.',
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: <Widget>[
                  ActionChip(
                    label: Text(
                      bill != null ? 'Pas (${formatRupiah(totalBayar)})' : 'Pas',
                    ),
                    onPressed:
                        bill != null ? () => _setCashNominal(totalBayar) : null,
                  ),
                  for (final denom in <int>[10000, 20000, 50000, 100000])
                    ActionChip(
                      label: Text(formatRupiah(denom)),
                      onPressed: () => _setCashNominal(denom),
                    ),
                ],
              ),
            ] else if (_metodeBayar == MetodeBayar.tempo) ...<Widget>[
              const InfoBannerBox(
                icon: Icons.schedule,
                text:
                    'Tempo: total tagihan menjadi piutang pasien (tidak menambah kas shift). '
                    'Pelunasan dicatat di menu Keuangan oleh APJ/Apoteker Pendamping.',
              ),
            ] else ...<Widget>[
              TextField(
                controller: _refBayarController,
                decoration: const InputDecoration(
                  labelText: 'Referensi Transfer / QRIS (Opsional)',
                ),
              ),
            ],
            const SizedBox(height: 12),
            const Divider(),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 8),
              title: const Text('Rincian dan catatan nota'),
              children: [
                TextField(
                  controller: _diskonNotaController,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Diskon Nota (Rp)',
                    prefixText: 'Rp ',
                  ),
                ),
                if (widget.evaluasi.requiresResep || widget.resepDetail != null) ...<Widget>[
                  const SizedBox(height: 10),
                  TextField(
                    controller: _tuslahController,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Tuslah / Embalase (Rp, transparan di struk)',
                      prefixText: 'Rp ',
                    ),
                  ),
                ],

                const SizedBox(height: 10),
                TextField(
                  controller: _kasirController,
                  decoration: const InputDecoration(labelText: 'Nama Kasir'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _catatanController,
                  decoration: const InputDecoration(
                    labelText: 'Catatan Nota (Opsional)',
                  ),
                ),
                const SizedBox(height: 12),
                if (bill != null) ...<Widget>[
                  _PayRow('Subtotal', formatRupiah(bill.subtotal)),
                  if (bill.diskonNota > 0)
                    _PayRow('Diskon Nota', '-${formatRupiah(bill.diskonNota)}'),
                  if (bill.tuslahEmbalase > 0)
                    _PayRow(
                      'Tuslah / Embalase',
                      formatRupiah(bill.tuslahEmbalase),
                    ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PayRow extends StatelessWidget {
  const _PayRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
