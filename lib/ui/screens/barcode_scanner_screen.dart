import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../theme/app_theme.dart';

class BarcodeScannerScreen extends StatefulWidget {
  const BarcodeScannerScreen({
    super.key,
    this.title = 'Pindai Barcode / QR Obat',
  });

  final String title;

  @override
  State<BarcodeScannerScreen> createState() => _BarcodeScannerScreenState();
}

class _BarcodeScannerScreenState extends State<BarcodeScannerScreen> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    detectionTimeoutMs: 450,
  );
  final TextEditingController _manualController = TextEditingController();
  bool _handled = false;
  bool _retryingCamera = false;

  @override
  void dispose() {
    _manualController.dispose();
    unawaited(_controller.dispose());
    super.dispose();
  }

  void _completeWithCode(String raw) {
    final code = raw.trim();
    if (_handled || code.isEmpty || !mounted) return;
    _handled = true;
    Navigator.of(context).pop(code);
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue;
      if (value != null && value.trim().isNotEmpty) {
        _completeWithCode(value);
        return;
      }
    }
  }

  Future<void> _toggleTorchSafe() async {
    try {
      await _controller.toggleTorch();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Senter tidak tersedia pada perangkat ini: $e')),
      );
    }
  }

  Future<void> _switchCameraSafe() async {
    try {
      await _controller.switchCamera();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal mengganti kamera: $e')),
      );
    }
  }

  Future<void> _retryCameraSafe() async {
    if (_retryingCamera || _handled || !mounted) return;
    setState(() => _retryingCamera = true);
    try {
      await _controller.start();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal memulai ulang kamera: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _retryingCamera = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: <Widget>[
          ValueListenableBuilder<MobileScannerState>(
            valueListenable: _controller,
            builder: (context, state, _) {
              final torchOn = state.torchState == TorchState.on;
              final canSwitchCamera = state.isInitialized &&
                  (state.availableCameras == null ||
                      state.availableCameras! > 1);
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  IconButton(
                    tooltip: torchOn ? 'Matikan Senter' : 'Nyalakan Senter',
                    onPressed: state.isInitialized
                        ? () => unawaited(_toggleTorchSafe())
                        : null,
                    icon: Icon(torchOn ? Icons.flash_on : Icons.flash_off),
                  ),
                  IconButton(
                    tooltip: 'Ganti Kamera',
                    onPressed: canSwitchCamera
                        ? () => unawaited(_switchCameraSafe())
                        : null,
                    icon: const Icon(Icons.cameraswitch_outlined),
                  ),
                ],
              );
            },
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                MobileScanner(
                  controller: _controller,
                  onDetect: _onDetect,
                  errorBuilder: (context, error) {
                    return ColoredBox(
                      color: const Color(0xFF101828),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              const Icon(
                                Icons.videocam_off_outlined,
                                color: Colors.white70,
                                size: 48,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Kamera tidak dapat dibuka: ${error.errorDetails?.message ?? error.errorCode.name}',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white),
                              ),
                              const SizedBox(height: 8),
                              const Text(
                                'Pastikan izin kamera aktif atau masukkan kode barcode secara manual di bawah.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 16),
                              ElevatedButton.icon(
                                onPressed: _retryingCamera
                                    ? null
                                    : () => unawaited(_retryCameraSafe()),
                                icon: const Icon(Icons.refresh),
                                label: Text(
                                  _retryingCamera
                                      ? 'Memuat Kamera...'
                                      : 'Coba Lagi',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                IgnorePointer(
                  child: Center(
                    child: Container(
                      width: 250,
                      height: 170,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.9),
                          width: 2.2,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 14,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        'Arahkan kamera ke barcode 1D, 2D GS1, atau QR BPOM',
                        style: TextStyle(color: Colors.white, fontSize: 12.5),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(
            color: AppTheme.surfaceWhite,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: SafeArea(
              top: false,
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _manualController,
                      textInputAction: TextInputAction.done,
                      onSubmitted: _completeWithCode,
                      decoration: const InputDecoration(
                        labelText: 'Atau ketik kode manual',
                        hintText: 'Barcode / SKU / string GS1',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: () => _completeWithCode(_manualController.text),
                    child: const Text('Pakai'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
