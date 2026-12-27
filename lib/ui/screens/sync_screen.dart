import 'package:material_ui/material_ui.dart';

import '../../data/repositories/sync_repository.dart';
import '../../domain/enums/sync_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/sync_models.dart';
import '../../services/sync_client.dart';
import '../theme/app_theme.dart';
import '../widgets/farmasi_badges.dart';
import 'sync_reconciliation_screen.dart';

class SyncScreen extends StatefulWidget {
  const SyncScreen({
    super.key,
    required this.syncRepository,
    this.onDataSynced,
  });

  final SyncRepository syncRepository;
  final VoidCallback? onDataSynced;

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  final _deviceNameCtrl = TextEditingController();
  final _serverUrlCtrl = TextEditingController();

  bool _isLoading = true;
  bool _isBusy = false;
  String? _errorMessage;
  String? _connectionInfo;
  bool _connectionError = false;
  SyncPairingCodeResult? _activePairingCode;

  SyncState? _state;
  int _pendingOutbox = 0;
  int _openConflicts = 0;
  int _openCriticalConflicts = 0;
  List<RegisteredSyncDevice> _devices = const <RegisteredSyncDevice>[];
  String? _devicesError;
  List<SyncAuditLogEntry> _auditLogs = const <SyncAuditLogEntry>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _deviceNameCtrl.dispose();
    _serverUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final state = await widget.syncRepository.getSyncState();
      final pending = await widget.syncRepository.countPendingOutbox();
      final open = await widget.syncRepository.countOpenConflicts();
      final critical = await widget.syncRepository.countOpenConflicts(
        criticalOnly: true,
      );
      final logs = await widget.syncRepository.listAuditLogs(limit: 10);

      var devices = const <RegisteredSyncDevice>[];
      String? devicesErr;
      if (state.isPaired && state.deviceRole == DeviceRole.utama) {
        try {
          devices = await widget.syncRepository.listRegisteredDevices();
        } catch (e) {
          devicesErr = 'Daftar perangkat tidak termuat saat offline: $e';
        }
      }

      if (!mounted) return;
      _deviceNameCtrl.text = state.deviceName;
      _serverUrlCtrl.text = state.serverUrl ?? '';
      setState(() {
        _state = state;
        _pendingOutbox = pending;
        _openConflicts = open;
        _openCriticalConflicts = critical;
        _auditLogs = logs;
        _devices = devices;
        _devicesError = devicesErr;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Gagal memuat status sinkronisasi: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _saveServerAndName() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _connectionInfo = null;
      _connectionError = false;
    });
    try {
      await widget.syncRepository.updateDeviceConfig(
        deviceName: _deviceNameCtrl.text,
        serverUrl: _serverUrlCtrl.text.trim(),
      );
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      setState(() {
        _connectionInfo = 'Identitas & URL server tersimpan.';
        _connectionError = false;
      });
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _connectionInfo = e.message;
        _connectionError = true;
      });
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _testConnection() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _connectionInfo = null;
      _connectionError = false;
    });
    try {
      final health = await widget.syncRepository.testConnection(
        _serverUrlCtrl.text,
      );
      if (!mounted) return;
      setState(() {
        _connectionInfo =
            'Koneksi OK (status: ${health.status}, latest seq: ${health.latestServerSeq}).';
        _connectionError = false;
      });
    } on DomainValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _connectionInfo = e.message;
        _connectionError = true;
      });
    } on SyncClientException catch (e) {
      if (!mounted) return;
      setState(() {
        _connectionInfo = e.message;
        _connectionError = true;
      });
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _openBootstrapDialog() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BootstrapPrimaryDialog(
        syncRepository: widget.syncRepository,
        initialServerUrl: _serverUrlCtrl.text,
        initialDeviceName: _deviceNameCtrl.text,
      ),
    );
    if (ok == true && mounted) {
      await _load();
      widget.onDataSynced?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Perangkat Utama berhasil di-bootstrap ke server.'),
        ),
      );
    }
  }

  Future<void> _openClaimDialog() async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ClaimPairingDialog(
        syncRepository: widget.syncRepository,
        initialServerUrl: _serverUrlCtrl.text,
        initialDeviceName: _deviceNameCtrl.text.isEmpty ||
                _deviceNameCtrl.text == 'Perangkat Utama'
            ? 'Perangkat Pendamping'
            : _deviceNameCtrl.text,
      ),
    );
    if (ok == true && mounted) {
      await _load();
      widget.onDataSynced?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pairing Perangkat Pendamping berhasil.'),
        ),
      );
    }
  }

  Future<void> _createPairingCode() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      final res = await widget.syncRepository.createPairingCode();
      if (!mounted) return;
      setState(() => _activePairingCode = res);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal membuat kode pairing: $e')),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _revokeDevice(RegisteredSyncDevice device) async {
    if (_isBusy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Cabut Akses Perangkat?'),
        content: Text(
          'Perangkat "${device.deviceName}" (${device.deviceCode}) akan diblokir untuk push/pull sync.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.dangerRed,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Cabut Akses'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _isBusy = true);
    try {
      await widget.syncRepository.revokeDevice(device.deviceId);
      if (!mounted) return;
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mencabut perangkat: $e')),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _enqueueInitialSnapshot() async {
    final state = _state;
    if (_isBusy || state == null || !state.isPaired ||
        state.deviceRole != DeviceRole.utama) {
      return;
    }
    setState(() => _isBusy = true);
    try {
      final added = await widget.syncRepository.enqueueInitialSnapshot();
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            added > 0
                ? '$added event inisialisasi data awal masuk antrean sync.'
                : 'Seluruh data awal sudah ada di antrean sync.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengantrekan snapshot awal: $e')),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _syncNow() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      final res = await widget.syncRepository.syncNow();
      if (!mounted) return;
      await _load();
      widget.onDataSynced?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Sync selesai: ${res.pushedCount} terkirim, ${res.appliedCount} diterima, ${res.openConflictCount} konflik terbuka.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sinkronisasi gagal: $e')),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _toggleControlledLock() async {
    if (_isBusy) return;
    final state = _state;
    if (state == null || state.deviceRole == DeviceRole.utama) return;
    if (state.batasiTerkendaliUtama) {
      final unlocked = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ApjUnlockDialog(syncRepository: widget.syncRepository),
      );
      if (unlocked == true && mounted) {
        await _load();
        widget.onDataSynced?.call();
      }
    } else {
      setState(() => _isBusy = true);
      try {
        await widget.syncRepository.setBatasiTerkendaliUtama(batasi: true);
        if (!mounted) return;
        await _load();
        widget.onDataSynced?.call();
      } finally {
        if (mounted) setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _openReconciliation() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SyncReconciliationScreen(
          syncRepository: widget.syncRepository,
          onReconciled: widget.onDataSynced,
        ),
      ),
    );
    if (!mounted) return;
    await _load();
    widget.onDataSynced?.call();
  }

  /// Dua aksi berdampingan hanya bila layar cukup lebar dan teks tidak
  /// diperbesar; selain itu ditumpuk agar tidak meluap pada 360x640 teks 130%.
  Widget _responsivePair(BuildContext context, Widget first, Widget second) {
    final narrow = MediaQuery.sizeOf(context).width < 380 ||
        MediaQuery.textScalerOf(context).scale(1) > 1.15;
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

  @override
  Widget build(BuildContext context) {
    final state = _state;
    return PopScope(
      canPop: !_isBusy,
      child: Scaffold(
        backgroundColor: AppTheme.canvasBg,
        appBar: AppBar(
          title: const Text('Sinkronisasi 2 Perangkat'),
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: _isBusy ? null : () => Navigator.of(context).maybePop(),
          ),
          actions: <Widget>[
            IconButton(
              tooltip: 'Muat Ulang',
              onPressed: _isBusy ? null : _load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: _isLoading && state == null
            ? const Center(child: CircularProgressIndicator())
            : _errorMessage != null && state == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Icon(
                            Icons.cloud_off_outlined,
                            size: 44,
                            color: AppTheme.dangerRed,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _errorMessage!,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton.icon(
                            onPressed: _load,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Coba Lagi'),
                          ),
                        ],
                      ),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: () async {
                      if (!_isBusy) await _load();
                    },
                    child: ListView(
                      key: const Key('sync_scroll'),
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                      children: <Widget>[
                        if (_openConflicts > 0) ...<Widget>[
                          Card(
                            color: _openCriticalConflicts > 0
                                ? const Color(0xFFFEE2E2)
                                : AppTheme.warningBg,
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    '$_openConflicts Konflik Rekonsiliasi Terbuka'
                                    '${_openCriticalConflicts > 0 ? ' ($_openCriticalConflicts Obat Terkendali)' : ''}',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: _openCriticalConflicts > 0
                                          ? AppTheme.criticalDarkRed
                                          : AppTheme.warningText,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  SizedBox(
                                    width: double.infinity,
                                    child: ElevatedButton.icon(
                                      onPressed: _openReconciliation,
                                      icon: const Icon(
                                        Icons.rule_folder_outlined,
                                      ),
                                      label: const Text(
                                        'Buka Layar Rekonsiliasi Sync',
                                        textAlign: TextAlign.center,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        _buildIdentityCard(state!),
                        const SizedBox(height: 12),
                        _buildServerCard(state),
                        const SizedBox(height: 12),
                        _buildSyncActionsCard(state),
                        const SizedBox(height: 12),
                        _buildPairingCard(state),
                        const SizedBox(height: 12),
                        _buildControlledLockCard(state),
                        const SizedBox(height: 12),
                        _buildAuditCard(),
                      ],
                    ),
                  ),
      ),
    );
  }

  Widget _buildIdentityCard(SyncState state) {
    final statusColor = switch (state.lastSyncStatus) {
      SyncStatus.sukses => AppTheme.submitTeal,
      SyncStatus.peringatanKonflik => const Color(0xFFB45309),
      SyncStatus.gagal => AppTheme.dangerRed,
      SyncStatus.belumPernah => AppTheme.textSecondary,
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Identitas Perangkat',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.brandBlue,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                StatusPill(
                  text: 'Kode ${state.deviceCode}',
                  color: AppTheme.brandBlue,
                  filled: true,
                ),
                StatusPill(
                  text: state.deviceRole.label,
                  color: state.deviceRole == DeviceRole.utama
                      ? AppTheme.submitTeal
                      : const Color(0xFF1E40AF),
                ),
                StatusPill(
                  text: state.lastSyncStatus.label,
                  color: statusColor,
                ),
                StatusPill(
                  text: 'ID ${state.shortDeviceId}',
                  color: AppTheme.textSecondary,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Nama: ${state.deviceName} | Antrean outbox: $_pendingOutbox event | Seq terakhir: ${state.lastPulledSeq}',
              style: const TextStyle(fontSize: 13),
            ),
            if (state.lastSyncAt != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                'Sinkronisasi terakhir: ${state.lastSyncAt}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
            if ((state.lastSyncError ?? '').isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              InfoBannerBox(
                isWarning: true,
                icon: Icons.error_outline,
                text: 'Error sync terakhir: ${state.lastSyncError}',
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildServerCard(SyncState state) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Server Sync Privat (Tailscale IP 100.x)',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.brandBlue,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('sync_nama_perangkat'),
              controller: _deviceNameCtrl,
              decoration: const InputDecoration(labelText: 'Nama Perangkat'),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('sync_url_server'),
              controller: _serverUrlCtrl,
              decoration: const InputDecoration(
                labelText: 'URL Server Sync (IP Tailscale)',
                hintText: 'http://100.72.10.19:8443',
              ),
            ),
            if (_connectionInfo != null) ...<Widget>[
              const SizedBox(height: 10),
              InfoBannerBox(
                isWarning: _connectionError,
                icon: _connectionError
                    ? Icons.error_outline
                    : Icons.check_circle_outline,
                text: _connectionInfo!,
              ),
            ],
            const SizedBox(height: 10),
            _responsivePair(
              context,
              OutlinedButton.icon(
                onPressed: _isBusy ? null : _testConnection,
                icon: const Icon(Icons.network_check),
                label: const Text('Tes Koneksi', textAlign: TextAlign.center),
              ),
              ElevatedButton.icon(
                onPressed: _isBusy ? null : _saveServerAndName,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Simpan URL', textAlign: TextAlign.center),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSyncActionsCard(SyncState state) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Sinkronisasi Data',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.brandBlue,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _isBusy || !state.isPaired ||
                        state.deviceRole != DeviceRole.utama
                    ? null
                    : _enqueueInitialSnapshot,
                icon: const Icon(Icons.cloud_upload_outlined),
                label: const Text('Unggah Data Awal ke Server (Inisialisasi)'),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _isBusy || !state.isPaired ? null : _syncNow,
                icon: const Icon(Icons.sync),
                label: Text(
                  _isBusy
                      ? 'Menyinkronkan...'
                      : 'Sinkronkan Sekarang ($_pendingOutbox)',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                onPressed: _openReconciliation,
                icon: const Icon(Icons.fact_check_outlined),
                label: Text(
                  'Lihat Daftar & Riwayat Rekonsiliasi ($_openConflicts terbuka)',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Tiga aksi pairing ditumpuk penuh selebar kartu supaya label panjang tidak
  /// terpotong pada layar 360 dp dengan teks 130%.
  Widget _pairingActions(SyncState state) {
    final canCreateCode = state.isPaired && state.deviceRole == DeviceRole.utama;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        OutlinedButton.icon(
          onPressed: _isBusy ? null : _openBootstrapDialog,
          icon: const Icon(Icons.admin_panel_settings_outlined),
          label: const Text(
            'Bootstrap Perangkat Utama',
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _isBusy ? null : _openClaimDialog,
          icon: const Icon(Icons.phonelink_setup),
          label: const Text(
            'Klaim Sebagai Pendamping',
            textAlign: TextAlign.center,
          ),
        ),
        if (canCreateCode) ...<Widget>[
          const SizedBox(height: 8),
          ElevatedButton.icon(
            key: const Key('sync_buat_kode_pairing'),
            onPressed: _isBusy ? null : _createPairingCode,
            icon: const Icon(Icons.qr_code_2),
            label: const Text('Buat Kode Pairing', textAlign: TextAlign.center),
          ),
        ],
      ],
    );
  }

  Widget _buildPairingCard(SyncState state) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Pairing Perangkat (Utama & Pendamping)',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.brandBlue,
              ),
            ),
            const SizedBox(height: 10),
            _pairingActions(state),
            if (_activePairingCode != null) ...<Widget>[
              const SizedBox(height: 10),
              InfoBannerBox(
                icon: Icons.vpn_key_outlined,
                text:
                    'Kode Pairing Sekali Pakai: ${_activePairingCode!.pairingCode}\nBerlaku sampai: ${_activePairingCode!.expiresAt}',
              ),
            ],
            if (_devicesError != null) ...<Widget>[
              const SizedBox(height: 10),
              InfoBannerBox(
                isWarning: true,
                icon: Icons.wifi_off,
                text: _devicesError!,
              ),
            ],
            if (_devices.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              const Text(
                'Perangkat Terdaftar:',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
              const SizedBox(height: 4),
              ..._devices.map(
                (d) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${d.deviceName} (Kode ${d.deviceCode})'),
                  subtitle: Text(
                    '${d.deviceRole.label}${d.revoked ? ' | DICABUT' : ''}',
                  ),
                  trailing: (d.deviceId != state.deviceId && !d.revoked)
                      ? TextButton(
                          onPressed: _isBusy ? null : () => _revokeDevice(d),
                          child: const Text(
                            'Cabut',
                            style: TextStyle(color: AppTheme.dangerRed),
                          ),
                        )
                      : null,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildControlledLockCard(SyncState state) {
    final isUtama = state.deviceRole == DeviceRole.utama;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Kunci Obat Terkendali (Single-Issuer SP/SO)',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.brandBlue,
              ),
            ),
            const SizedBox(height: 6),
            InfoBannerBox(
              isWarning: !isUtama && !state.batasiTerkendaliUtama,
              icon: isUtama
                  ? Icons.verified_user_outlined
                  : (state.batasiTerkendaliUtama
                      ? Icons.lock_outline
                      : Icons.lock_open),
              text: isUtama
                  ? 'Perangkat ini berstatus Perangkat Utama. Penerbitan SP Terkendali, finalisasi Stok Opname, dan penjualan obat terkendali diizinkan penuh. Tombol buka-kunci lokal hanya aktif di Perangkat Pendamping.'
                  : (state.batasiTerkendaliUtama
                      ? 'Aktif (Disarankan): Penjualan offline obat NPP/OOT/Prekursor, penerbitan SP Terkendali, dan finalisasi Stok Opname dibatasi hanya di Perangkat Utama saat perangkat ini berperan sebagai Pendamping.'
                      : 'Dibuka Sementara (Otorisasi APJ): Perangkat Pendamping diizinkan memproses obat terkendali & finalisasi SO. Pastikan selisih direkonsiliasi APJ.'),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('sync_toggle_controlled_lock_button'),
                onPressed: (_isBusy || isUtama) ? null : _toggleControlledLock,
                icon: Icon(
                  isUtama
                      ? Icons.verified_user_outlined
                      : (state.batasiTerkendaliUtama
                          ? Icons.lock_open
                          : Icons.lock),
                ),
                label: Text(
                  isUtama
                      ? 'Buka-Kunci Lokal Nonaktif (Perangkat Utama)'
                      : (state.batasiTerkendaliUtama
                          ? 'Buka-Kunci Kontrol APJ'
                          : 'Aktifkan Kembali Kunci Perangkat Utama'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAuditCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Audit Log Sync Terbaru',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.brandBlue,
              ),
            ),
            const SizedBox(height: 8),
            if (_auditLogs.isEmpty)
              const Text(
                'Belum ada aktivitas audit sync.',
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
              )
            else
              ..._auditLogs.map(
                (log) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${log.waktuLog} | ${log.aksi} (${log.petugas})',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                      if ((log.catatan ?? '').isNotEmpty)
                        Text(
                          log.catatan!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BootstrapPrimaryDialog extends StatefulWidget {
  const _BootstrapPrimaryDialog({
    required this.syncRepository,
    required this.initialServerUrl,
    required this.initialDeviceName,
  });

  final SyncRepository syncRepository;
  final String initialServerUrl;
  final String initialDeviceName;

  @override
  State<_BootstrapPrimaryDialog> createState() =>
      _BootstrapPrimaryDialogState();
}

class _BootstrapPrimaryDialogState extends State<_BootstrapPrimaryDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _urlCtrl;
  final _secretCtrl = TextEditingController();
  late final TextEditingController _nameCtrl;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: widget.initialServerUrl);
    _nameCtrl = TextEditingController(
      text: widget.initialDeviceName.trim().isEmpty
          ? 'Perangkat Utama'
          : widget.initialDeviceName,
    );
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _secretCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await widget.syncRepository.bootstrapAsPrimary(
        serverUrl: _urlCtrl.text,
        bootstrapSecret: _secretCtrl.text,
        deviceName: _nameCtrl.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isSaving,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Bootstrap Perangkat Utama'),
        content: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              TextFormField(
                controller: _urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'URL Server Sync HTTPS *',
                ),
                validator: (v) => (v ?? '').trim().isEmpty
                    ? 'URL server wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _secretCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Bootstrap Secret Server *',
                ),
                validator: (v) => (v ?? '').trim().isEmpty
                    ? 'Bootstrap secret wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nama Perangkat Utama',
                ),
              ),
              if (_error != null) ...<Widget>[
                const SizedBox(height: 10),
                InfoBannerBox(
                  isWarning: true,
                  icon: Icons.error_outline,
                  text: _error!,
                ),
              ],
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: _isSaving ? null : _submit,
            child: Text(_isSaving ? 'Memproses...' : 'Hubungkan'),
          ),
        ],
      ),
    );
  }
}

class _ClaimPairingDialog extends StatefulWidget {
  const _ClaimPairingDialog({
    required this.syncRepository,
    required this.initialServerUrl,
    required this.initialDeviceName,
  });

  final SyncRepository syncRepository;
  final String initialServerUrl;
  final String initialDeviceName;

  @override
  State<_ClaimPairingDialog> createState() => _ClaimPairingDialogState();
}

class _ClaimPairingDialogState extends State<_ClaimPairingDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _urlCtrl;
  final _codeCtrl = TextEditingController();
  late final TextEditingController _nameCtrl;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: widget.initialServerUrl);
    _nameCtrl = TextEditingController(text: widget.initialDeviceName);
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await widget.syncRepository.claimAsCompanion(
        serverUrl: _urlCtrl.text,
        pairingCode: _codeCtrl.text,
        deviceName: _nameCtrl.text,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isSaving,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Pairing Perangkat Pendamping'),
        content: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              TextFormField(
                controller: _urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'URL Server Sync HTTPS *',
                ),
                validator: (v) => (v ?? '').trim().isEmpty
                    ? 'URL server wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _codeCtrl,
                decoration: const InputDecoration(
                  labelText: 'Kode Pairing Sekali Pakai *',
                ),
                validator: (v) => (v ?? '').trim().isEmpty
                    ? 'Kode pairing wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nama Perangkat Pendamping',
                ),
              ),
              if (_error != null) ...<Widget>[
                const SizedBox(height: 10),
                InfoBannerBox(
                  isWarning: true,
                  icon: Icons.error_outline,
                  text: _error!,
                ),
              ],
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: _isSaving ? null : _submit,
            child: Text(_isSaving ? 'Mengklaim...' : 'Klaim Pairing'),
          ),
        ],
      ),
    );
  }
}

class _ApjUnlockDialog extends StatefulWidget {
  const _ApjUnlockDialog({required this.syncRepository});

  final SyncRepository syncRepository;

  @override
  State<_ApjUnlockDialog> createState() => _ApjUnlockDialogState();
}

class _ApjUnlockDialogState extends State<_ApjUnlockDialog> {
  final _formKey = GlobalKey<FormState>();
  final _apjCtrl = TextEditingController();
  final _sipaCtrl = TextEditingController();
  final _alasanCtrl = TextEditingController();
  bool _isSaving = false;
  String? _error;

  @override
  void dispose() {
    _apjCtrl.dispose();
    _sipaCtrl.dispose();
    _alasanCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await widget.syncRepository.setBatasiTerkendaliUtama(
        batasi: false,
        namaApoteker: _apjCtrl.text,
        nomorSipa: _sipaCtrl.text,
        alasan: _alasanCtrl.text,
        petugas: _apjCtrl.text.trim(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _isSaving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isSaving,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Otorisasi Buka-Kunci APJ'),
        content: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const InfoBannerBox(
                isWarning: true,
                icon: Icons.security,
                text:
                    'Tindakan ini mengizinkan Perangkat Pendamping memproses obat terkendali (NPP/OOT/Prekursor), SP Terkendali, & finalisasi Stok Opname. Catatan SIPA akan masuk audit log permanen.',
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _apjCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nama Apoteker (APJ) *',
                ),
                validator: (v) => (v ?? '').trim().isEmpty
                    ? 'Nama Apoteker wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _sipaCtrl,
                decoration: const InputDecoration(labelText: 'Nomor SIPA *'),
                validator: (v) => (v ?? '').trim().isEmpty
                    ? 'Nomor SIPA wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _alasanCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Alasan Operasional *',
                ),
                validator: (v) => (v ?? '').trim().isEmpty
                    ? 'Alasan operasional wajib diisi.'
                    : null,
              ),
              if (_error != null) ...<Widget>[
                const SizedBox(height: 10),
                InfoBannerBox(
                  isWarning: true,
                  icon: Icons.error_outline,
                  text: _error!,
                ),
              ],
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: _isSaving ? null : _submit,
            child: Text(_isSaving ? 'Menyimpan...' : 'Buka Kunci'),
          ),
        ],
      ),
    );
  }
}
