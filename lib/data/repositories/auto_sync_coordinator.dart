import 'dart:async';

import 'sync_repository.dart';
import 'transaksi_repository.dart';

/// Auto-sync v0.19.0: tarik/push berkala selama aplikasi terbuka dan perangkat
/// sudah pairing, plus dorongan segera setelah transaksi penjualan tersimpan.
///
/// Push tidak pernah menggagalkan transaksi: kegagalan diam-diam dan periodic
/// timer mengirim event yang tertinggal pada giliran berikutnya. Antrean
/// offline (`sync_outbox`) tidak berubah.
class AutoSyncCoordinator {
  AutoSyncCoordinator({
    required SyncRepository syncRepository,
    required TransaksiRepository transaksiRepository,
    this.interval = const Duration(seconds: 45),
  })  : _syncRepository = syncRepository,
        _transaksiRepository = transaksiRepository;

  final SyncRepository _syncRepository;
  final TransaksiRepository _transaksiRepository;
  final Duration interval;

  Timer? _timer;
  bool _disposed = false;

  bool get isRunning => _timer != null;

  /// Mulai timer berkala dan pasang pemicu pasca-penjualan. Aman dipanggil
  /// ulang (idempoten); timer existing tidak direset.
  void start() {
    if (_timer != null) return;
    _transaksiRepository.onPenjualanTersimpan = _syncAfterSale;
    _timer = Timer.periodic(interval, (_) => _tick());
  }

  /// Hentikan auto-sync dan lepas pemicu pasca-penjualan. Sinkron yang sedang
  /// berjalan tidak dibatalkan.
  void stop() {
    _timer?.cancel();
    _timer = null;
    _transaksiRepository.onPenjualanTersimpan = null;
  }

  void dispose() {
    _disposed = true;
    stop();
  }

  Future<void> _tick() async {
    // _syncInFlight di SyncRepository mencegah siklus ganda; cek pairing
    // melalui syncNow sendiri agar satu-satunya sumber status tetap repository.
    if (_disposed) return;
    await syncSafely();
  }

  Future<void> _syncAfterSale() async {
    if (_disposed || !isRunning) return;
    await syncSafely();
  }

  /// Jalankan siklus sinkron tanpa melempar: kegagalan (offline, server tak
  /// terjangkau) diam-diam dan periodic retry mencakupnya.
  Future<void> syncSafely() async {
    try {
      await _syncRepository.syncNow();
    } catch (_) {
      // Offline: diam-diam saja. Timer berkala akan mencoba lagi.
    }
  }
}
