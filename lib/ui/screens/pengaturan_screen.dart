import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/repositories/pengaturan_repository.dart';
import '../../data/repositories/laporan_repository.dart';
import '../../data/repositories/sync_repository.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/pengaturan_apotek.dart';
import '../../domain/models/sync_models.dart';
import '../../domain/utils/esc_pos_encoder.dart';
import '../../services/thermal_printer_service.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';
import '../widgets/sticky_save_bar.dart';
import 'sync_reconciliation_screen.dart';
import 'sync_screen.dart';

import 'ai/foto.dart';

class PengaturanScreen extends StatefulWidget {
  const PengaturanScreen({
    super.key,
    required this.pengaturanRepository,
    required this.thermalPrinterService,
    this.laporanRepository,
    this.syncRepository,
    this.refreshSignal,
    this.clock,
    this.onSaved,
  });

  final PengaturanRepository pengaturanRepository;
  final ThermalPrinterService thermalPrinterService;
  final LaporanRepository? laporanRepository;
  final SyncRepository? syncRepository;
  final ValueListenable<int>? refreshSignal;
  final DateTime Function()? clock;
  final VoidCallback? onSaved;

  @override
  State<PengaturanScreen> createState() => _PengaturanScreenState();
}

class _PengaturanScreenState extends State<PengaturanScreen> {
  final _formKey = GlobalKey<FormState>();
  final _namaApotekCtrl = TextEditingController();
  final _alamatCtrl = TextEditingController();
  final _teleponCtrl = TextEditingController();
  final _siaCtrl = TextEditingController();
  final _apotekerCtrl = TextEditingController();
  final _sipaCtrl = TextEditingController();
  final _kasirCtrl = TextEditingController();
  final _footerCtrl = TextEditingController();
  final _jamOperasionalCtrl = TextEditingController();
  final _ambangCtrl = TextEditingController();
  bool _ambangKustom = false;
  int? _labaBersihBerjalan;

  bool _isLoading = true;
  bool _isSaving = false;
  bool _loadingPrinters = false;
  bool _testingPrint = false;
  String? _errorMessage;
  String? _printerStatusMessage;
  bool _printerStatusWarning = false;

  PengaturanApotek? _current;
  List<PairedBluetoothPrinter> _pairedPrinters =
      const <PairedBluetoothPrinter>[];
  SyncState? _syncState;
  int _pendingOutbox = 0;
  int _openConflicts = 0;
  int _openCriticalConflicts = 0;

  @override
  void initState() {
    super.initState();
    widget.refreshSignal?.addListener(_onExternalRefresh);
    _loadPengaturan();
  }

  @override
  void didUpdateWidget(covariant PengaturanScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      oldWidget.refreshSignal?.removeListener(_onExternalRefresh);
      widget.refreshSignal?.addListener(_onExternalRefresh);
    }
  }

  @override
  void dispose() {
    widget.refreshSignal?.removeListener(_onExternalRefresh);
    _namaApotekCtrl.dispose();
    _alamatCtrl.dispose();
    _teleponCtrl.dispose();
    _siaCtrl.dispose();
    _apotekerCtrl.dispose();
    _sipaCtrl.dispose();
    _kasirCtrl.dispose();
    _footerCtrl.dispose();
    _jamOperasionalCtrl.dispose();
    _ambangCtrl.dispose();
    super.dispose();
  }

  void _onExternalRefresh() {
    _refreshSyncSummary();
  }

  /// Dua field/aksi berdampingan hanya bila layar cukup lebar dan teks tidak
  /// diperbesar; selain itu ditumpuk agar tidak meluap pada 360x640 teks 130%.
  Widget _responsivePair(BuildContext context, Widget first, Widget? second) {
    final narrow = MediaQuery.sizeOf(context).width < 380 ||
        MediaQuery.textScalerOf(context).scale(1) > 1.15;
    if (second == null) return first;
    if (narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[first, const SizedBox(height: 10), second],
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

  Future<void> _refreshSyncSummary() async {
    final syncRepo = widget.syncRepository;
    if (syncRepo == null) return;
    try {
      final state = await syncRepo.getSyncState();
      final pending = await syncRepo.countPendingOutbox();
      final open = await syncRepo.countOpenConflicts();
      final critical = await syncRepo.countOpenConflicts(criticalOnly: true);
      if (!mounted) return;
      setState(() {
        _syncState = state;
        _pendingOutbox = pending;
        _openConflicts = open;
        _openCriticalConflicts = critical;
      });
    } catch (_) {
      // Abaikan kegagalan ringkasan sync agar pengaturan utama tetap bisa diakses.
    }
  }

  Future<void> _loadPengaturan() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final cfg = await widget.pengaturanRepository.getPengaturan();
      SyncState? syncState;
      var pendingOutbox = 0;
      var openConflicts = 0;
      var openCriticalConflicts = 0;
      final syncRepo = widget.syncRepository;
      if (syncRepo != null) {
        syncState = await syncRepo.getSyncState();
        pendingOutbox = await syncRepo.countPendingOutbox();
        openConflicts = await syncRepo.countOpenConflicts();
        openCriticalConflicts = await syncRepo.countOpenConflicts(
          criticalOnly: true,
        );
      }
      var labaBersih = 0;
      final laporanRepo = widget.laporanRepository;
      if (laporanRepo != null) {
        final now = (widget.clock ?? DateTime.now)();
        String two(int n) => n.toString().padLeft(2, '0');
        try {
          final lr = await laporanRepo.labaRugi(
            tanggalAwal: '${now.year}-${two(now.month)}-01',
            tanggalAkhir: '${now.year}-${two(now.month)}-${two(now.day)}',
          );
          labaBersih = lr.labaBersih;
        } catch (_) {
          // Laporan belum bisa dihitung; contoh nominal tampil sebagai rumus.
          labaBersih = 0;
        }
      }
      if (!mounted) return;
      _applyToForm(cfg);
      setState(() {
        _current = cfg;
        _labaBersihBerjalan = labaBersih;
        _ambangKustom = !const <int>{1, 2, 5}
            .contains(cfg.ambangMaterialitasPersen);
        _ambangCtrl.text = cfg.ambangMaterialitasPersen.toString();
        _syncState = syncState;
        _pendingOutbox = pendingOutbox;
        _openConflicts = openConflicts;
        _openCriticalConflicts = openCriticalConflicts;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Gagal memuat pengaturan: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _openSyncScreen() async {
    final syncRepo = widget.syncRepository;
    if (syncRepo == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SyncScreen(
          syncRepository: syncRepo,
          onDataSynced: () {
            widget.onSaved?.call();
          },
        ),
      ),
    );
    if (!mounted) return;
    await _loadPengaturan();
  }

  Future<void> _openSyncReconciliation() async {
    final syncRepo = widget.syncRepository;
    if (syncRepo == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SyncReconciliationScreen(
          syncRepository: syncRepo,
          onReconciled: () {
            widget.onSaved?.call();
          },
        ),
      ),
    );
    if (!mounted) return;
    await _loadPengaturan();
  }

  void _applyToForm(PengaturanApotek cfg) {
    _namaApotekCtrl.text = cfg.namaApotek;
    _alamatCtrl.text = cfg.alamatApotek ?? '';
    _teleponCtrl.text = cfg.teleponApotek ?? '';
    _siaCtrl.text = cfg.nomorSia ?? '';
    _apotekerCtrl.text = cfg.namaApoteker ?? '';
    _sipaCtrl.text = cfg.nomorSipa ?? '';
    _kasirCtrl.text = cfg.namaKasirDefault;
    _footerCtrl.text = cfg.footerStruk;
    _jamOperasionalCtrl.text = cfg.jamOperasional ?? '';
  }

  PengaturanApotek _buildModelFromForm() {
    final current = _current!;
    return current.copyWith(
      namaApotek: _namaApotekCtrl.text.trim(),
      alamatApotek: _alamatCtrl.text,
      clearAlamatApotek: _alamatCtrl.text.trim().isEmpty,
      teleponApotek: _teleponCtrl.text,
      clearTeleponApotek: _teleponCtrl.text.trim().isEmpty,
      nomorSia: _siaCtrl.text,
      clearNomorSia: _siaCtrl.text.trim().isEmpty,
      namaApoteker: _apotekerCtrl.text,
      clearNamaApoteker: _apotekerCtrl.text.trim().isEmpty,
      nomorSipa: _sipaCtrl.text,
      clearNomorSipa: _sipaCtrl.text.trim().isEmpty,
      namaKasirDefault: _kasirCtrl.text.trim(),
      footerStruk: _footerCtrl.text.trim(),
      jamOperasional: _jamOperasionalCtrl.text.trim(),
      clearJamOperasional: _jamOperasionalCtrl.text.trim().isEmpty,
      ambangMaterialitasPersen: _ambangKustom
          ? (int.tryParse(_ambangCtrl.text.trim()) ??
              current.ambangMaterialitasPersen)
          : current.ambangMaterialitasPersen,
    );
  }

  Future<void> _simpanPengaturan() async {
    if (_isSaving || _current == null) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      final saved =
          await widget.pengaturanRepository.savePengaturan(_buildModelFromForm());
      if (!mounted) return;
      setState(() {
        _current = saved;
        _isSaving = false;
      });
      widget.onSaved?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pengaturan apotek tersimpan.')),
      );
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _isSaving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Gagal menyimpan pengaturan: $e';
        _isSaving = false;
      });
    }
  }

  Future<void> _showBluetoothPermissionDialog(String detailMessage) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Izin Perangkat Terdekat (Bluetooth)'),
        content: Text(
          '$detailMessage\n\nAktifkan izin "Perangkat Terdekat (Bluetooth)" di Setelan Aplikasi agar aplikasi dapat membaca printer thermal paired dan mengirim struk Bluetooth. Cetak Dokumen Nota 80 mm atau A4 ke printer Wi-Fi tidak memerlukan izin Bluetooth.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tutup'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              final opened = await widget.thermalPrinterService.openAppSettings();
              if (!opened && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Buka Setelan Android > Aplikasi > Apotek Pribadi > Izin > Perangkat Terdekat (Bluetooth).',
                    ),
                  ),
                );
              }
            },
            child: const Text('Buka Setelan Aplikasi'),
          ),
        ],
      ),
    );
  }

  Future<void> _cariPrinterPaired() async {
    if (_loadingPrinters) return;
    setState(() {
      _loadingPrinters = true;
      _printerStatusMessage = null;
      _printerStatusWarning = false;
    });
    try {
      final list = await widget.thermalPrinterService.listPairedDevices();
      if (!mounted) return;
      setState(() {
        _pairedPrinters = list;
        _loadingPrinters = false;
        if (list.isEmpty) {
          _printerStatusWarning = true;
          _printerStatusMessage =
              'Belum ada perangkat Bluetooth terpasang (paired). Buka Setelan Bluetooth HP untuk pairing terlebih dahulu.';
        }
      });
    } on PrinterException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingPrinters = false;
        _printerStatusWarning = true;
        _printerStatusMessage = e.message;
      });
      if (e.code == 'PERMISSION_DENIED') {
        await _showBluetoothPermissionDialog(e.message);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingPrinters = false;
        _printerStatusWarning = true;
        _printerStatusMessage = 'Gagal memuat daftar printer: $e';
      });
    }
  }

  Future<void> _pilihPrinter(PairedBluetoothPrinter device) async {
    try {
      final updated = await widget.pengaturanRepository.savePrinter(
        macAddress: device.address,
        printerName: device.name,
      );
      if (!mounted) return;
      setState(() {
        _current = (_current ?? updated).copyWith(
          printerMacAddress: updated.printerMacAddress,
          printerNama: updated.printerNama,
          updatedAt: updated.updatedAt,
        );
        _printerStatusWarning = false;
        _printerStatusMessage =
            'Printer default diatur ke ${device.name} (${device.address}).';
      });
      widget.onSaved?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _printerStatusWarning = true;
        _printerStatusMessage = 'Gagal menyimpan printer: $e';
      });
    }
  }

  Future<void> _hapusPrinter() async {
    try {
      final updated = await widget.pengaturanRepository.clearPrinter();
      if (!mounted) return;
      setState(() {
        _current = (_current ?? updated).copyWith(
          clearPrinter: true,
          updatedAt: updated.updatedAt,
        );
        _printerStatusWarning = false;
        _printerStatusMessage = 'Printer default dihapus.';
      });
      widget.onSaved?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _printerStatusWarning = true;
        _printerStatusMessage = 'Gagal menghapus printer default: $e';
      });
    }
  }

  Future<void> _tesCetak() async {
    if (_testingPrint) return;
    final current = _current;
    if (current == null) return;
    final mac = current.printerMacAddress;
    if (mac == null || mac.trim().isEmpty) {
      setState(() {
        _printerStatusWarning = true;
        _printerStatusMessage = 'Pilih printer Bluetooth terlebih dahulu.';
      });
      return;
    }

    setState(() {
      _testingPrint = true;
      _printerStatusMessage = null;
      _printerStatusWarning = false;
    });
    try {
      final model = _buildModelFromForm();
      final bytes = EscPosEncoder.encodeTestPrint(model);
      await widget.thermalPrinterService.printBytes(address: mac, bytes: bytes);
      if (!mounted) return;
      setState(() {
        _testingPrint = false;
        _printerStatusWarning = false;
        _printerStatusMessage =
            'Tes cetak berhasil dikirim ke ${_current?.printerNama ?? mac}.';
      });
    } on PrinterException catch (e) {
      if (!mounted) return;
      setState(() {
        _testingPrint = false;
        _printerStatusWarning = true;
        _printerStatusMessage = 'Tes cetak gagal: ${e.message}';
      });
      if (e.code == 'PERMISSION_DENIED') {
        await _showBluetoothPermissionDialog(e.message);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testingPrint = false;
        _printerStatusWarning = true;
        _printerStatusMessage = 'Tes cetak gagal: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.canvasBg,
      appBar: AppBar(title: const Text('Pengaturan Apotek & Struk')),
      bottomNavigationBar: (_isLoading || _current == null)
          ? null
          : Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: StickySaveBar(
                key: const Key('pengaturan_simpan'),
                label: 'Simpan Pengaturan',
                isSaving: _isSaving,
                onPressed: _simpanPengaturan,
              ),
            ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    final current = _current;
    if (current == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(_errorMessage ?? 'Pengaturan belum dapat dimuat.'),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _loadPengaturan,
                child: const Text('Coba Lagi'),
              ),
            ],
          ),
        ),
      );
    }

    return Form(
      key: _formKey,
      child: ListView(
        key: const Key('pengaturan_form_scroll'),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
        children: <Widget>[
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
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Profil Apotek (Header Struk)',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.brandBlue,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _namaApotekCtrl,
                    decoration: const InputDecoration(labelText: 'Nama Apotek *'),
                    validator: (val) => (val ?? '').trim().isEmpty
                        ? 'Nama apotek wajib diisi.'
                        : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _alamatCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Alamat Apotek'),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _teleponCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Nomor Telepon'),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _siaCtrl,
                    decoration: const InputDecoration(labelText: 'Nomor SIA'),
                  ),
                  const SizedBox(height: 10),
                  _responsivePair(
                    context,
                    TextFormField(
                      key: const Key('pengaturan_nama_apoteker'),
                      controller: _apotekerCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nama Apoteker',
                      ),
                    ),
                    TextFormField(
                      key: const Key('pengaturan_nomor_sipa'),
                      controller: _sipaCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nomor SIPA',
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _kasirCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nama Kasir Default',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Format Struk & Pembulatan',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.brandBlue,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Lebar Kertas Thermal',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: <Widget>[
                      ChoiceChip(
                        label: const Text('58 mm (32 kolom)'),
                        selected: current.lebarKertasMm == 58,
                        onSelected: (_) => setState(
                          () => _current = current.copyWith(lebarKertasMm: 58),
                        ),
                      ),
                      ChoiceChip(
                        label: const Text('80 mm (48 kolom)'),
                        selected: current.lebarKertasMm == 80,
                        onSelected: (_) => setState(
                          () => _current = current.copyWith(lebarKertasMm: 80),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: current.tampilkanBatchEdStruk,
                    onChanged: (v) => setState(
                      () => _current =
                          current.copyWith(tampilkanBatchEdStruk: v),
                    ),
                    title: const Text('Tampilkan Batch & ED di Struk'),
                    subtitle: const Text(
                      'Default OFF agar struk ringkas; nyalakan bila ingin mencantumkan nomor batch & ED per item.',
                    ),
                  ),
                  SwitchListTile(
                    key: const Key('pengaturan_mode_pkp_switch'),
                    contentPadding: EdgeInsets.zero,
                    value: current.modePkp,
                    onChanged: (v) => setState(
                      () => _current = current.copyWith(modePkp: v),
                    ),
                    title: const Text('Mode PKP (PPN Masukan & Keluaran)'),
                    subtitle: const Text(
                      'Aktifkan bila apotek sudah ditetapkan PKP: jurnal memisahkan PPN Masukan dan PPN Keluaran, biaya batch eksklusi PPN.',
                    ),
                  ),
                  SwitchListTile(
                    key: const Key('pengaturan_auto_cut_switch'),
                    contentPadding: EdgeInsets.zero,
                    value: current.autoCutThermal,
                    onChanged: (v) => setState(
                      () => _current = current.copyWith(autoCutThermal: v),
                    ),
                    title: const Text('Auto-Cut Kertas Thermal (ESC/POS)'),
                    subtitle: const Text(
                      'Matikan bila memakai printer 58 mm portabel tanpa pisau pemotong agar tidak mencetak karakter aneh.',
                    ),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    key: ValueKey<int>(current.pembulatanTunaiKelipatan),
                    initialValue: current.pembulatanTunaiKelipatan,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Pembulatan Tunai',
                    ),
                    items: const <DropdownMenuItem<int>>[
                      DropdownMenuItem<int>(
                        value: 0,
                        child: Text('Tanpa Pembulatan (Rp 0)'),
                      ),
                      DropdownMenuItem<int>(
                        value: 100,
                        child: Text('Kelipatan Rp 100 terdekat'),
                      ),
                      DropdownMenuItem<int>(
                        value: 500,
                        child: Text('Kelipatan Rp 500 terdekat'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        setState(
                          () => _current =
                              current.copyWith(pembulatanTunaiKelipatan: v),
                        );
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  InfoBannerBox(
                    icon: Icons.account_balance_outlined,
                    text: current.modePkp
                        ? 'Status Pajak: PKP (Pengusaha Kena Pajak). Jurnal memisahkan PPN Masukan dan PPN Keluaran; biaya persediaan dicatat eksklusi PPN.'
                        : 'Status Pajak: Non-PKP UMKM (PPN penjualan nonaktif per PMK 197/2013 jo. PMK 164/2023). Aktifkan saklar Mode PKP bila apotek sudah ditetapkan PKP.',
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    controller: _footerCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Footer Struk'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Akuntansi & Pelaporan',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.brandBlue,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Ambang Materialitas',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<int>(
                    key: const Key('pengaturan_ambang_dropdown'),
                    initialValue: _ambangKustom ? -1 : _current!.ambangMaterialitasPersen,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Ambang materialitas (% laba bersih)',
                    ),
                    items: const <DropdownMenuItem<int>>[
                      DropdownMenuItem<int>(value: 1, child: Text('1%')),
                      DropdownMenuItem<int>(value: 2, child: Text('2% (default)')),
                      DropdownMenuItem<int>(value: 5, child: Text('5%')),
                      DropdownMenuItem<int>(value: -1, child: Text('Isian sendiri')),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() {
                        if (v == -1) {
                          _ambangKustom = true;
                        } else {
                          _ambangKustom = false;
                          _ambangCtrl.text = v.toString();
                          _current = _current!
                              .copyWith(ambangMaterialitasPersen: v);
                        }
                      });
                    },
                  ),
                  if (_ambangKustom) ...<Widget>[
                    const SizedBox(height: 8),
                    TextFormField(
                      key: const Key('pengaturan_ambang_kustom_field'),
                      controller: _ambangCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Isian sendiri (1-100)',
                      ),
                      validator: (v) {
                        final n = int.tryParse(v?.trim() ?? '');
                        if (n == null || n < 1 || n > 100) {
                          return 'Isi angka 1 sampai 100.';
                        }
                        return null;
                      },
                      onChanged: (v) {
                        final n = int.tryParse(v.trim());
                        if (n != null && n >= 1 && n <= 100) {
                          setState(
                            () => _current = _current!
                                .copyWith(ambangMaterialitasPersen: n),
                          );
                        }
                      },
                    ),
                  ],
                  const SizedBox(height: 8),
                  InfoBannerBox(
                    icon: Icons.account_balance_wallet_outlined,
                    text: (() {
                      final laba = _labaBersihBerjalan ?? 0;
                      final persen = _current!.ambangMaterialitasPersen;
                      final contoh = laba * persen ~/ 100;
                      return laba == 0
                          ? 'Nilai ambang = laba bersih periode sebelum pajak '
                              'x $persen%. Label Parsial, diagnostik subledger, '
                              'dan tutup buku memakai ambang ini.'
                          : 'Contoh: laba bersih berjalan Rp$laba, ambang '
                              '$persen% = Rp$contoh. Label Parsial, diagnostik '
                              'subledger, dan tutup buku memakai ambang ini.';
                    })(),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Printer Thermal Bluetooth (ESC/POS)',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.brandBlue,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Struk Bluetooth ESC/POS memerlukan printer thermal paired dan alamat MAC di bawah ini. Cetak Dokumen Nota 80 mm atau A4 membuka dialog cetak Android (termasuk printer Wi-Fi seperti HP DeskJet) tanpa pengaturan MAC atau izin Bluetooth.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (current.printerMacAddress != null) ...<Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            'Printer aktif: ${current.printerNama ?? 'Printer'}\nMAC: ${current.printerMacAddress}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: _hapusPrinter,
                          child: const Text('Hapus'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ] else
                    const Text(
                      'Belum ada printer default terpilih.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  if (_printerStatusMessage != null) ...<Widget>[
                    const SizedBox(height: 8),
                    InfoBannerBox(
                      text: _printerStatusMessage!,
                      isWarning: _printerStatusWarning,
                      icon: _printerStatusWarning
                          ? Icons.warning_amber_rounded
                          : Icons.print_outlined,
                    ),
                  ],
                  const SizedBox(height: 10),
                  _responsivePair(
                    context,
                    OutlinedButton.icon(
                      onPressed: _loadingPrinters ? null : _cariPrinterPaired,
                      icon: const Icon(Icons.bluetooth_searching),
                      label: Text(
                        _loadingPrinters
                            ? 'Memuat...'
                            : 'Cari Printer Paired',
                        textAlign: TextAlign.center,
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: _testingPrint ? null : _tesCetak,
                      icon: const Icon(Icons.print_outlined),
                      label: Text(
                        _testingPrint ? 'Mencetak...' : 'Tes Cetak',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                  if (_pairedPrinters.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 10),
                    const Text(
                      'Pilih Printer Terpasang:',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    ..._pairedPrinters.map((d) {
                      final selected = current.printerMacAddress == d.address;
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          selected
                              ? Icons.check_circle
                              : Icons.bluetooth_connected,
                          color: selected
                              ? const Color(0xFF1B7F3A)
                              : AppTheme.brandBlue,
                        ),
                        title: Text(d.name),
                        subtitle: Text(d.address),
                        trailing: Text(selected ? 'Aktif' : 'Pilih'),
                        onTap: () => _pilihPrinter(d),
                      );
                    }),
                  ],
                  const SizedBox(height: 10),
                  const InfoBannerBox(
                    text:
                        'Panduan Pairing: 1) Nyalakan printer Bluetooth thermal. 2) Buka Pengaturan Bluetooth Android lalu Pair perangkat printer (PIN umumnya 0000 atau 1234). 3) Kembali ke layar ini dan ketuk Cari Printer Paired.',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Kebijakan Pengguna, Shift, & Jam Operasional',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.brandBlue,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: current.wajibPinShift,
                    onChanged: (v) => setState(
                      () => _current = current.copyWith(wajibPinShift: v),
                    ),
                    title: const Text('Wajib PIN 6 Digit saat Buka/Tutup Shift'),
                    subtitle: const Text(
                      'PIN disimpan hanya sebagai hash PBKDF2-HMAC-SHA256 dengan salt acak (tidak pernah polos).',
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: current.wajibApjAksiSensitif,
                    onChanged: (v) => setState(
                      () => _current =
                          current.copyWith(wajibApjAksiSensitif: v),
                    ),
                    title: const Text('Wajib Otorisasi APJ untuk Aksi Sensitif'),
                    subtitle: const Text(
                      'Berlaku untuk void terkendali, selisih opname terkendali, salinan resep/iter, dan buka-kunci perangkat pendamping.',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: const Key('pengaturan_jam_operasional'),
                    controller: _jamOperasionalCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Jam Operasional Apotek (Opsional)',
                      hintText: 'Contoh: Senin-Sabtu 08.00-21.00',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          const Card(
            key: Key('pengaturan_data_lokal_card'),
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Data Lokal & Cadangan',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.brandBlue,
                    ),
                  ),
                  SizedBox(height: 8),
                  InfoBannerBox(
                    icon: Icons.storage_outlined,
                    text:
                        'Pengaturan tidak menyediakan tindakan cadangkan, pulihkan, atau reset data. Sinkronisasi antarperangkat bukan pengganti cadangan.',
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Lihat nomor versi terpasang di Setelan Android > Aplikasi > Apotek Pribadi.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textSecondary,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.syncRepository != null) ...<Widget>[
            const SizedBox(height: 14),
            _buildSyncCard(),
          ],
          ListTile(title: const Text('Foto produk dan faktur • Gemini'),
            onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const FotoPage(null)))),
        ],
      ),
    );
  }

  Widget _buildSyncCard() {
    final sync = _syncState;
    final statusLabel = sync == null
        ? 'Memuat status...'
        : sync.isPaired
            ? '${sync.deviceRole.label} (Kode ${sync.deviceCode}) • ${sync.lastSyncStatus.label}'
            : '${sync.deviceRole.label} (Kode ${sync.deviceCode}) • Belum terhubung server';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Sinkronisasi 2 Perangkat (Tailscale HTTPS)',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.brandBlue,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              statusLabel,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              'Antrean kirim (outbox): $_pendingOutbox event • Konflik terbuka: $_openConflicts',
              style: const TextStyle(
                fontSize: 12.5,
                color: AppTheme.textSecondary,
              ),
            ),
            if (_openConflicts > 0) ...<Widget>[
              const SizedBox(height: 8),
              InfoBannerBox(
                isWarning: true,
                icon: _openCriticalConflicts > 0
                    ? Icons.gpp_maybe_outlined
                    : Icons.warning_amber_rounded,
                text: _openCriticalConflicts > 0
                    ? 'Terdapat $_openCriticalConflicts konflik kritis obat terkendali ($_openConflicts total). Selesaikan Berita Acara Rekonsiliasi APJ.'
                    : 'Terdapat $_openConflicts konflik sync terbuka yang memerlukan rekonsiliasi.',
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: _responsivePair(
                context,
                ElevatedButton.icon(
                  key: const Key('pengaturan_kelola_sync'),
                  onPressed: _openSyncScreen,
                  icon: const Icon(Icons.sync),
                  label: const Text(
                    'Kelola Sinkronisasi',
                    textAlign: TextAlign.center,
                  ),
                ),
                _openConflicts > 0
                    ? OutlinedButton.icon(
                        key: const Key('pengaturan_rekonsiliasi'),
                        onPressed: _openSyncReconciliation,
                        icon: const Icon(Icons.fact_check_outlined),
                        label: Text(
                          'Rekonsiliasi ($_openConflicts)',
                          textAlign: TextAlign.center,
                        ),
                      )
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
