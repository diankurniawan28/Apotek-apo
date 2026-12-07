import 'package:flutter/services.dart';

class PairedBluetoothPrinter {
  const PairedBluetoothPrinter({
    required this.name,
    required this.address,
  });

  final String name;
  final String address;
}

class PrinterException implements Exception {
  const PrinterException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

abstract class ThermalPrinterService {
  Future<List<PairedBluetoothPrinter>> listPairedDevices();

  Future<void> printBytes({
    required String address,
    required Uint8List bytes,
  });

  Future<bool> openAppSettings() async => false;
}

class MethodChannelThermalPrinterService implements ThermalPrinterService {
  MethodChannelThermalPrinterService({
    MethodChannel? channel,
  }) : _channel = channel ??
            const MethodChannel('id.apotekpribadi.app/thermal_printer');

  final MethodChannel _channel;

  @override
  Future<List<PairedBluetoothPrinter>> listPairedDevices() async {
    try {
      final raw = await _channel.invokeListMethod<dynamic>('listPairedDevices');
      if (raw == null) return const <PairedBluetoothPrinter>[];
      return raw.whereType<Map<Object?, Object?>>().map((entry) {
        return PairedBluetoothPrinter(
          name: (entry['name'] as String?) ?? 'Printer Bluetooth',
          address: (entry['address'] as String?) ?? '',
        );
      }).where((p) => p.address.trim().isNotEmpty).toList();
    } on PlatformException catch (e) {
      throw PrinterException(
        e.message ?? 'Gagal membaca daftar printer Bluetooth.',
        code: e.code,
      );
    } on MissingPluginException {
      throw const PrinterException(
        'Layanan printer Bluetooth hanya tersedia di perangkat Android.',
        code: 'UNSUPPORTED_PLATFORM',
      );
    }
  }

  @override
  Future<void> printBytes({
    required String address,
    required Uint8List bytes,
  }) async {
    if (address.trim().isEmpty) {
      throw const PrinterException(
        'Printer Bluetooth belum dipilih di Pengaturan.',
        code: 'NO_PRINTER',
      );
    }
    try {
      await _channel.invokeMethod<void>(
        'printBytes',
        <String, Object?>{
          'address': address.trim(),
          'bytes': bytes,
        },
      );
    } on PlatformException catch (e) {
      throw PrinterException(
        e.message ?? 'Gagal mencetak ke printer Bluetooth.',
        code: e.code,
      );
    } on MissingPluginException {
      throw const PrinterException(
        'Cetak Bluetooth tidak tersedia di platform ini.',
        code: 'UNSUPPORTED_PLATFORM',
      );
    }
  }

  @override
  Future<bool> openAppSettings() async {
    try {
      final opened = await _channel.invokeMethod<bool>('openAppSettings');
      return opened ?? true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}

class FakeThermalPrinterService implements ThermalPrinterService {
  FakeThermalPrinterService({
    this.pairedDevices = const <PairedBluetoothPrinter>[
      PairedBluetoothPrinter(name: 'RPP02N-Thermal', address: '00:11:22:33:44:55'),
    ],
    this.shouldFailList = false,
    this.shouldFailPrint = false,
    this.failMessage = 'Printer sedang mati atau di luar jangkauan.',
    this.failCode,
  });

  List<PairedBluetoothPrinter> pairedDevices;
  bool shouldFailList;
  bool shouldFailPrint;
  String failMessage;
  String? failCode;
  int openAppSettingsCalls = 0;
  final List<({String address, Uint8List bytes})> printedJobs =
      <({String address, Uint8List bytes})>[];

  @override
  Future<List<PairedBluetoothPrinter>> listPairedDevices() async {
    if (shouldFailList) {
      throw PrinterException(failMessage, code: failCode ?? 'BLUETOOTH_DISABLED');
    }
    return pairedDevices;
  }

  @override
  Future<void> printBytes({
    required String address,
    required Uint8List bytes,
  }) async {
    if (shouldFailPrint) {
      throw PrinterException(failMessage, code: failCode ?? 'PRINT_IO_ERROR');
    }
    printedJobs.add((address: address, bytes: bytes));
  }

  @override
  Future<bool> openAppSettings() async {
    openAppSettingsCalls++;
    return true;
  }
}
