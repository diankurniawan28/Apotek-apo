import 'package:material_ui/material_ui.dart';

import '../../data/repositories/pengaturan_repository.dart';
import '../../data/repositories/transaksi_repository.dart';
import '../../domain/enums/kasir_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/pengaturan_apotek.dart';
import '../../domain/models/transaksi.dart';
import '../../domain/utils/kepatuhan_evaluator.dart';
import '../../domain/utils/pembayaran_calculator.dart';
import '../../domain/utils/rupiah.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../../services/thermal_printer_service.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';
import '../widgets/sticky_save_bar.dart';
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
    this.clock,
  });

  final List<CartItemRequest> items;
  final EvaluasiKepatuhan evaluasi;
  final PengaturanApotek pengaturan;
  final TransaksiRepository transaksiRepository;
  final PengaturanRepository pengaturanRepository;
  final ThermalPrinterService thermalPrinterService;
  final DateTime Function()? clock;

  @override
  State<KasirCheckoutScreen> createState() => _KasirCheckoutScreenState();
}

class _KasirCheckoutScreenState extends State<KasirCheckoutScreen> {
  final _scrollController = ScrollController();

  late final TextEditingController _diskonNotaController;
  late final TextEditingController _nominalDiterimaController;
  late final TextEditingController _refBayarController;
  late final TextEditingController _kasirController;
  late final TextEditingController _catatanController;

  late final TextEditingController _noResepController;
  late final TextEditingController _tanggalResepController;
  late final TextEditingController _namaDokterController;
  late final TextEditingController _sipDokterController;
  late final TextEditingController _namaPasienController;
  late final TextEditingController _alamatPasienController;
  late final TextEditingController _noHpPasienController;
  late final TextEditingController _usiaPasienController;
  late final TextEditingController _noIdentitasController;
  late final TextEditingController _catatanPenyerahanController;

  MetodeBayar _metodeBayar = MetodeBayar.tunai;
  bool _verifikasiResepAsli = false;
  bool _konfirmasiUsia18Wajar = false;
  bool _konfirmasiEdukasiOwa = false;
  bool _konfirmasiCekLasa = false;
  bool _itemJumlahSesuaiResep = false;
  bool _isSaving = false;
  String? _errorMessage;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  List<int> get _subtotalItems => widget.items
      .map((i) => (i.qtyInput * i.satuan.hargaJual) - i.diskonItem)
      .toList();

  @override
  void initState() {
    super.initState();
    _diskonNotaController = TextEditingController(text: '0');
    _refBayarController = TextEditingController();
    _kasirController =
        TextEditingController(text: widget.pengaturan.namaKasirDefault);
    _catatanController = TextEditingController();

    _noResepController = TextEditingController();
    _tanggalResepController =
        TextEditingController(text: formatIsoDate(_now()));
    _namaDokterController = TextEditingController();
    _sipDokterController = TextEditingController();
    _namaPasienController = TextEditingController();
    _alamatPasienController = TextEditingController();
    _noHpPasienController = TextEditingController();
    _usiaPasienController = TextEditingController();
    _noIdentitasController = TextEditingController();
    _catatanPenyerahanController = TextEditingController();

    final summary = _computePreviewSummary(nominalOverride: 0);
    _nominalDiterimaController =
        TextEditingController(text: '${summary?.totalBayar ?? 0}');
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _diskonNotaController.dispose();
    _nominalDiterimaController.dispose();
    _refBayarController.dispose();
    _kasirController.dispose();
    _catatanController.dispose();
    _noResepController.dispose();
    _tanggalResepController.dispose();
    _namaDokterController.dispose();
    _sipDokterController.dispose();
    _namaPasienController.dispose();
    _alamatPasienController.dispose();
    _noHpPasienController.dispose();
    _usiaPasienController.dispose();
    _noIdentitasController.dispose();
    _catatanPenyerahanController.dispose();
    super.dispose();
  }

  RingkasanPembayaran? _computePreviewSummary({int? nominalOverride}) {
    try {
      final diskon = parseRupiahInput(
        _diskonNotaController.text,
        fieldName: 'Diskon nota',
      );
      final subtotal = _subtotalItems.fold<int>(0, (s, v) => s + v);
      if (diskon > subtotal) return null;
      final sebelumBulat = subtotal - diskon;
      final pembulatan = hitungPembulatanTunai(
        totalSebelumBulat: sebelumBulat,
        metodeBayar: _metodeBayar,
        kelipatan: widget.pengaturan.pembulatanTunaiKelipatan,
      );
      final totalBayar = sebelumBulat + pembulatan;
      final diterima = nominalOverride ??
          (_metodeBayar == MetodeBayar.tunai
              ? parseRupiahInput(
                  _nominalDiterimaController.text,
                  fieldName: 'Nominal diterima',
                )
              : totalBayar);
      return RingkasanPembayaran(
        subtotal: subtotal,
        diskonNota: diskon,
        pajakNominal: 0,
        pembulatanNominal: pembulatan,
        totalBayar: totalBayar,
        nominalDiterima: diterima,
        kembalian: diterima >= totalBayar ? diterima - totalBayar : 0,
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
    final picked = await showDatePicker(
      context: context,
      initialDate: _now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _tanggalResepController.text = formatIsoDate(picked);
    });
  }

  Future<void> _simpanTransaksi() async {
    setState(() => _errorMessage = null);
    try {
      final diskonNota = parseRupiahInput(
        _diskonNotaController.text,
        fieldName: 'Diskon nota',
      );
      final int? nominalDiterima = _metodeBayar == MetodeBayar.tunai
          ? parseRupiahInput(
              _nominalDiterimaController.text,
              fieldName: 'Nominal diterima',
              allowEmptyAsZero: false,
            )
          : null;

      final infoInput = InfoFarmasiInput(
        noResep: _noResepController.text,
        tanggalResep: _tanggalResepController.text,
        namaDokter: _namaDokterController.text,
        sipDokter: _sipDokterController.text,
        namaPasien: _namaPasienController.text,
        alamatPasien: _alamatPasienController.text,
        noHpPasien: _noHpPasienController.text,
        usiaPasien: _usiaPasienController.text,
        noIdentitasPembeli: _noIdentitasController.text,
        verifikasiResepAsli: _verifikasiResepAsli,
        konfirmasiUsia18Wajar: _konfirmasiUsia18Wajar,
        konfirmasiEdukasiOwa: _konfirmasiEdukasiOwa,
        konfirmasiCekLasa: _konfirmasiCekLasa,
        catatanPenyerahan: _catatanPenyerahanController.text,
        itemJumlahSesuaiResep: _itemJumlahSesuaiResep,
      );

      setState(() => _isSaving = true);
      final detail = await widget.transaksiRepository.simpanPenjualan(
        items: widget.items,
        infoFarmasi: infoInput,
        metodeBayar: _metodeBayar,
        diskonNota: diskonNota,
        nominalDiterima: nominalDiterima,
        referensiPembayaran: _refBayarController.text,
        namaKasir: _kasirController.text,
        catatan: _catatanController.text,
      );
      final latestPengaturan =
          await widget.pengaturanRepository.getPengaturan();
      if (!mounted) return;

      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => TransaksiSuksesScreen(
            detail: detail,
            pengaturan: latestPengaturan,
            thermalPrinterService: widget.thermalPrinterService,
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
    }
  }

  void _handleError(String message) {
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
    final preview = _computePreviewSummary();
    final totalBayar = preview?.totalBayar ?? 0;
    final ev = widget.evaluasi;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(title: const Text('Checkout & Kepatuhan')),
      bottomNavigationBar: StickySaveBar(
        label: 'Bayar & Simpan (${formatRupiah(totalBayar)})',
        isSaving: _isSaving,
        onPressed: _simpanTransaksi,
      ),
      body: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: <Widget>[
          if (_errorMessage != null) ...<Widget>[
            InfoBannerBox(
              text: _errorMessage!,
              isWarning: true,
              icon: Icons.error_outline,
            ),
            const SizedBox(height: 12),
          ],
          _buildItemsSummaryCard(),
          const SizedBox(height: 14),
          _buildComplianceSection(ev),
          const SizedBox(height: 14),
          _buildPaymentSection(preview),
        ],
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
            if (ev.kategori == KategoriKepatuhan.reguler)
              const InfoBannerBox(
                text:
                    'Kategori Reguler / Obat Bebas: tidak memerlukan formulir kepatuhan tambahan.',
              ),
            if (ev.kategori == KategoriKepatuhan.nppOotKeras) ...<Widget>[
              const InfoBannerBox(
                isWarning: true,
                icon: Icons.gpp_maybe_outlined,
                text:
                    'Wajib resep asli lengkap (NPP / OOT Golongan Keras). Hard-block jika data resep atau pasien tidak lengkap.',
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _noResepController,
                decoration: const InputDecoration(labelText: 'Nomor Resep *'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _tanggalResepController,
                decoration: InputDecoration(
                  labelText: 'Tanggal Resep *',
                  suffixIcon: IconButton(
                    tooltip: 'Pilih tanggal resep',
                    onPressed: _pickTanggalResep,
                    icon: const Icon(Icons.calendar_today_outlined),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _namaDokterController,
                decoration: const InputDecoration(labelText: 'Nama Dokter *'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _sipDokterController,
                decoration: const InputDecoration(labelText: 'SIP Dokter (Opsional)'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _namaPasienController,
                decoration: const InputDecoration(labelText: 'Nama Pasien *'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _alamatPasienController,
                maxLines: 2,
                decoration: const InputDecoration(labelText: 'Alamat Pasien *'),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _noHpPasienController,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(labelText: 'No. HP (Opsional)'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _usiaPasienController,
                      decoration: const InputDecoration(labelText: 'Usia (Opsional)'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (ev.requiresFullOwaResep)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _itemJumlahSesuaiResep,
                  onChanged: (v) =>
                      setState(() => _itemJumlahSesuaiResep = v ?? false),
                  title: const Text(
                    'Item dan jumlah diserahkan sesuai resep *',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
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
            ],
            if (ev.kategori == KategoriKepatuhan.kerasResep) ...<Widget>[
              InfoBannerBox(
                isWarning: true,
                icon: Icons.medical_information_outlined,
                text: ev.owaTanpaBatas.isNotEmpty
                    ? 'OWA tanpa batas maksimal di Master Obat wajib resep dokter lengkap: nomor dan tanggal resep, nama dokter, nama pasien, kecocokan item/jumlah, serta verifikasi resep asli oleh Apoteker.'
                    : (ev.owaMelebihiBatas.isNotEmpty
                        ? 'OWA yang melebihi batas wajib resep lengkap: nomor dan tanggal resep, nama dokter, nama pasien, serta verifikasi resep asli oleh Apoteker.'
                        : 'Penjualan Obat Keras non-OWA wajib atas resep dokter (hard-block non-resep).'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _namaPasienController,
                decoration: const InputDecoration(labelText: 'Nama Pasien *'),
              ),
              if (ev.requiresFullOwaResep) ...<Widget>[
                const SizedBox(height: 10),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _itemJumlahSesuaiResep,
                  onChanged: (v) =>
                      setState(() => _itemJumlahSesuaiResep = v ?? false),
                  title: const Text(
                    'Item dan jumlah diserahkan sesuai resep *',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              if (ev.requiresFullOwaResep) ...<Widget>[
                const SizedBox(height: 10),
                TextField(
                  controller: _tanggalResepController,
                  decoration: InputDecoration(
                    labelText: 'Tanggal Resep *',
                    suffixIcon: IconButton(
                      tooltip: 'Pilih tanggal resep',
                      onPressed: _pickTanggalResep,
                      icon: const Icon(Icons.calendar_today_outlined),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _noResepController,
                      decoration: InputDecoration(
                        labelText: ev.requiresFullOwaResep
                            ? 'Nomor Resep *'
                            : 'Nomor Resep (Opsional)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _namaDokterController,
                      decoration: InputDecoration(
                        labelText: ev.requiresFullOwaResep
                            ? 'Nama Dokter *'
                            : 'Nama Dokter (Opsional)',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _verifikasiResepAsli,
                onChanged: (v) =>
                    setState(() => _verifikasiResepAsli = v ?? false),
                title: Text(
                  ev.requiresFullOwaResep
                      ? 'Resep asli diterima & diverifikasi Apoteker *'
                      : 'Ada resep dokter *',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (ev.kategori == KategoriKepatuhan.prekursorOotBt) ...<Widget>[
              const InfoBannerBox(
                isWarning: true,
                icon: Icons.warning_amber_rounded,
                text:
                    'Peringatan Keras Prekursor / OOT Bebas Terbatas: waspadai penyalahgunaan dan pastikan pembelian dalam jumlah wajar.',
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _namaPasienController,
                decoration: const InputDecoration(
                  labelText: 'Nama Pembeli / Pasien *',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _noIdentitasController,
                decoration: const InputDecoration(
                  labelText: 'No. Identitas KTP/SIM (Opsional)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _alamatPasienController,
                decoration: const InputDecoration(
                  labelText: 'Alamat (Opsional)',
                ),
              ),
              const SizedBox(height: 6),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _konfirmasiUsia18Wajar,
                onChanged: (v) =>
                    setState(() => _konfirmasiUsia18Wajar = v ?? false),
                title: const Text(
                  'Usia >= 18 tahun (cek kartu identitas) & jumlah wajar *',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
            if (ev.kategori == KategoriKepatuhan.owa) ...<Widget>[
              const InfoBannerBox(
                text:
                    'Obat Wajib Apotek (OWA): catat nama pasien dan berikan edukasi/konseling.',
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _namaPasienController,
                decoration: const InputDecoration(labelText: 'Nama Pasien *'),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _usiaPasienController,
                      decoration: const InputDecoration(
                        labelText: 'Usia (Opsional)',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _alamatPasienController,
                      decoration: const InputDecoration(
                        labelText: 'Alamat (Opsional)',
                      ),
                    ),
                  ),
                ],
              ),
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
            if (ev.kategori != KategoriKepatuhan.reguler) ...<Widget>[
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

  Widget _buildPaymentSection(RingkasanPembayaran? preview) {
    final totalBayar = preview?.totalBayar ?? 0;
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
            TextField(
              controller: _diskonNotaController,
              keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Diskon Nota (Rp)',
                prefixText: 'Rp ',
              ),
            ),
            const SizedBox(height: 12),
            if (preview != null) ...<Widget>[
              _PayRow('Subtotal', formatRupiah(preview.subtotal)),
              if (preview.diskonNota > 0)
                _PayRow('Diskon Nota', '-${formatRupiah(preview.diskonNota)}'),
              if (preview.pembulatanNominal != 0)
                _PayRow(
                  'Pembulatan Tunai',
                  '${preview.pembulatanNominal > 0 ? '+' : '-'}${formatRupiah(preview.pembulatanNominal.abs())}',
                ),
              const Divider(height: 16),
              _PayRow(
                'TOTAL BAYAR',
                formatRupiah(preview.totalBayar),
                bold: true,
              ),
              const SizedBox(height: 12),
            ],
            const Text(
              'Metode Pembayaran',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: MetodeBayar.values.map((m) {
                return ChoiceChip(
                  label: Text(m.label),
                  selected: _metodeBayar == m,
                  onSelected: (_) {
                    setState(() {
                      _metodeBayar = m;
                      final next = _computePreviewSummary(nominalOverride: 0);
                      if (m == MetodeBayar.tunai && next != null) {
                        _nominalDiterimaController.text = '${next.totalBayar}';
                      }
                    });
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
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
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: <Widget>[
                  ActionChip(
                    label: Text('Pas (${formatRupiah(totalBayar)})'),
                    onPressed: () => _setCashNominal(totalBayar),
                  ),
                  for (final denom in <int>[10000, 20000, 50000, 100000])
                    ActionChip(
                      label: Text(formatRupiah(denom)),
                      onPressed: () => _setCashNominal(denom),
                    ),
                ],
              ),
              if (preview != null) ...<Widget>[
                const SizedBox(height: 10),
                _PayRow(
                  'Kembalian',
                  formatRupiah(preview.kembalian),
                  bold: true,
                ),
              ],
            ] else ...<Widget>[
              TextField(
                controller: _refBayarController,
                decoration: const InputDecoration(
                  labelText: 'Referensi Transfer / QRIS (Opsional)',
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _kasirController,
                    decoration: const InputDecoration(labelText: 'Nama Kasir'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _catatanController,
                    decoration: const InputDecoration(
                      labelText: 'Catatan Nota (Opsional)',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PayRow extends StatelessWidget {
  const _PayRow(this.label, this.value, {this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: bold ? 15 : 13.5,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: bold ? 16.5 : 13.5,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
