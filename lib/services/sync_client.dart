import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../domain/enums/sync_enums.dart';
import '../domain/models/domain_exceptions.dart';
import '../domain/models/sync_models.dart';

class SyncClientException implements Exception {
  const SyncClientException(
    this.message, {
    this.statusCode,
    this.code,
  });

  final String message;
  final int? statusCode;
  final String? code;

  @override
  String toString() => message;
}

abstract class SyncApiClient {
  Future<SyncHealthResponse> checkHealth(String serverUrl);

  Future<SyncPairingResult> bootstrap({
    required String serverUrl,
    required String bootstrapSecret,
    required String deviceId,
    required String deviceName,
  });

  Future<SyncPairingCodeResult> createPairingCode({
    required String serverUrl,
    required String authToken,
  });

  Future<SyncPairingResult> claimPairingCode({
    required String serverUrl,
    required String pairingCode,
    required String deviceId,
    required String deviceName,
  });

  Future<SyncPushResponse> pushEvents({
    required String serverUrl,
    required String authToken,
    required List<Map<String, Object?>> events,
  });

  Future<SyncPullResponse> pullEvents({
    required String serverUrl,
    required String authToken,
    required int sinceSeq,
    int limit = 100,
  });

  Future<List<RegisteredSyncDevice>> listDevices({
    required String serverUrl,
    required String authToken,
  });

  Future<void> revokeDevice({
    required String serverUrl,
    required String authToken,
    required String targetDeviceId,
  });
}

class HttpSyncClient implements SyncApiClient {
  HttpSyncClient({
    this.timeout = const Duration(seconds: 15),
    HttpClient Function()? httpClientFactory,
  }) : _httpClientFactory = httpClientFactory ?? HttpClient.new;

  final Duration timeout;
  final HttpClient Function() _httpClientFactory;

  static String normalizeServerUrl(String rawUrl) {
    return validateServerUrl(rawUrl).toString();
  }

  static Uri validateServerUrl(String rawUrl) {
    var trimmed = rawUrl.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.isEmpty) {
      throw const DomainValidationException('URL server sync wajib diisi.');
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.trim().isEmpty) {
      throw const DomainValidationException(
        'Format URL server sync tidak valid. Contoh: http://100.x.y.z:8443 atau https://apotek-sync.tailnet.ts.net',
      );
    }
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    if (scheme == 'https') {
      return uri;
    }
    if (scheme == 'http' && (isLoopbackHost(host) || isTailscaleHost(host))) {
      return uri;
    }
    throw const DomainValidationException(
      'URL server sync wajib HTTPS, atau HTTP hanya untuk alamat IP Tailscale (100.64.0.0/10) karena lalu lintasnya sudah terenkripsi WireGuard di dalam tailnet. HTTP ke alamat publik ditolak.',
    );
  }

  static bool isLoopbackHost(String host) =>
      host == '127.0.0.1' || host == 'localhost' || host == '::1';

  /// True untuk alamat IP Tailscale: IPv4 100.64.0.0/10 atau IPv6 fd7a:115c:a1e0::/48.
  /// Hanya alamat IP, bukan nama MagicDNS (*.ts.net).
  static bool isTailscaleHost(String host) {
    final parts = host.split('.');
    if (parts.length == 4) {
      final oktet = parts.map(int.tryParse).toList();
      if (oktet.any((v) => v == null)) return false;
      return oktet[0] == 100 && oktet[1]! >= 64 && oktet[1]! <= 127;
    }
    return host.startsWith('fd7a:115c:a1e0:');
  }

  @override
  Future<SyncHealthResponse> checkHealth(String serverUrl) async {
    final json = await _requestJson(
      method: 'GET',
      baseUrl: serverUrl,
      path: '/health',
    );
    return SyncHealthResponse(
      status: (json['status'] as String?) ?? 'ok',
      latestServerSeq: ((json['latest_server_seq'] as num?) ?? 0).toInt(),
    );
  }

  @override
  Future<SyncPairingResult> bootstrap({
    required String serverUrl,
    required String bootstrapSecret,
    required String deviceId,
    required String deviceName,
  }) async {
    final json = await _requestJson(
      method: 'POST',
      baseUrl: serverUrl,
      path: '/v1/pairing/bootstrap',
      body: <String, Object?>{
        'bootstrap_secret': bootstrapSecret,
        'device_id': deviceId,
        'device_name': deviceName,
      },
    );
    return SyncPairingResult(
      deviceId: json['device_id'] as String,
      deviceCode: json['device_code'] as String,
      deviceRole: DeviceRole.fromDb(json['device_role'] as String),
      authToken: json['auth_token'] as String,
    );
  }

  @override
  Future<SyncPairingCodeResult> createPairingCode({
    required String serverUrl,
    required String authToken,
  }) async {
    final json = await _requestJson(
      method: 'POST',
      baseUrl: serverUrl,
      path: '/v1/pairing/create',
      authToken: authToken,
      body: const <String, Object?>{},
    );
    return SyncPairingCodeResult(
      pairingCode: json['pairing_code'] as String,
      expiresAt: json['expires_at'] as String,
    );
  }

  @override
  Future<SyncPairingResult> claimPairingCode({
    required String serverUrl,
    required String pairingCode,
    required String deviceId,
    required String deviceName,
  }) async {
    final json = await _requestJson(
      method: 'POST',
      baseUrl: serverUrl,
      path: '/v1/pairing/claim',
      body: <String, Object?>{
        'pairing_code': pairingCode.trim().toUpperCase(),
        'device_id': deviceId,
        'device_name': deviceName,
      },
    );
    return SyncPairingResult(
      deviceId: json['device_id'] as String,
      deviceCode: json['device_code'] as String,
      deviceRole: DeviceRole.fromDb(json['device_role'] as String),
      authToken: json['auth_token'] as String,
    );
  }

  @override
  Future<SyncPushResponse> pushEvents({
    required String serverUrl,
    required String authToken,
    required List<Map<String, Object?>> events,
  }) async {
    final json = await _requestJson(
      method: 'POST',
      baseUrl: serverUrl,
      path: '/v1/sync/push',
      authToken: authToken,
      body: <String, Object?>{'events': events},
    );
    final rawResults = (json['results'] as List<Object?>?) ?? const <Object?>[];
    final results = rawResults
        .whereType<Map<Object?, Object?>>()
        .map((m) => m.cast<String, Object?>())
        .map(
          (m) => SyncPushItemResult(
            eventId: m['event_id'] as String,
            serverSeq: (m['server_seq'] as num).toInt(),
            status: m['status'] as String,
          ),
        )
        .toList();
    return SyncPushResponse(
      results: results,
      latestServerSeq: ((json['latest_server_seq'] as num?) ?? 0).toInt(),
    );
  }

  @override
  Future<SyncPullResponse> pullEvents({
    required String serverUrl,
    required String authToken,
    required int sinceSeq,
    int limit = 100,
  }) async {
    final json = await _requestJson(
      method: 'GET',
      baseUrl: serverUrl,
      path: '/v1/sync/pull?since_seq=$sinceSeq&limit=$limit',
      authToken: authToken,
    );
    final rawEvents = (json['events'] as List<Object?>?) ?? const <Object?>[];
    final events = rawEvents
        .whereType<Map<Object?, Object?>>()
        .map((m) => SyncPullEvent.fromJson(m.cast<String, Object?>()))
        .toList();
    return SyncPullResponse(
      events: events,
      nextSeq: ((json['next_seq'] as num?) ?? sinceSeq).toInt(),
      latestServerSeq: ((json['latest_server_seq'] as num?) ?? sinceSeq).toInt(),
      hasMore: (json['has_more'] as bool?) ?? false,
    );
  }

  @override
  Future<List<RegisteredSyncDevice>> listDevices({
    required String serverUrl,
    required String authToken,
  }) async {
    final json = await _requestJson(
      method: 'GET',
      baseUrl: serverUrl,
      path: '/v1/devices',
      authToken: authToken,
    );
    final rawDevices = (json['devices'] as List<Object?>?) ?? const <Object?>[];
    return rawDevices
        .whereType<Map<Object?, Object?>>()
        .map((m) => RegisteredSyncDevice.fromJson(m.cast<String, Object?>()))
        .toList();
  }

  @override
  Future<void> revokeDevice({
    required String serverUrl,
    required String authToken,
    required String targetDeviceId,
  }) async {
    await _requestJson(
      method: 'POST',
      baseUrl: serverUrl,
      path: '/v1/devices/${Uri.encodeComponent(targetDeviceId)}/revoke',
      authToken: authToken,
      body: const <String, Object?>{},
    );
  }

  Future<Map<String, Object?>> _requestJson({
    required String method,
    required String baseUrl,
    required String path,
    String? authToken,
    Map<String, Object?>? body,
  }) async {
    final baseUri = validateServerUrl(baseUrl);
    final targetUri = Uri.parse('${baseUri.toString()}$path');
    final client = _httpClientFactory();
    client.connectionTimeout = timeout;

    try {
      final request = await client.openUrl(method, targetUri).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (authToken != null && authToken.trim().isNotEmpty) {
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer ${authToken.trim()}',
        );
      }
      if (body != null) {
        final encoded = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.contentLength = encoded.length;
        request.add(encoded);
      }

      final response = await request.close().timeout(timeout);
      final rawText =
          await response.transform(utf8.decoder).join().timeout(timeout);
      Map<String, Object?> parsed = const <String, Object?>{};
      if (rawText.trim().isNotEmpty) {
        final decoded = jsonDecode(rawText);
        if (decoded is Map<Object?, Object?>) {
          parsed = decoded.cast<String, Object?>();
        }
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final serverMsg =
            (parsed['message'] as String?) ?? (parsed['error'] as String?);
        final serverCode = parsed['error'] as String?;
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw SyncClientException(
            serverMsg ??
                'Token perangkat ditolak atau sudah dicabut (HTTP ${response.statusCode}).',
            statusCode: response.statusCode,
            code: serverCode,
          );
        }
        throw SyncClientException(
          serverMsg ?? 'Server sync merespons HTTP ${response.statusCode}.',
          statusCode: response.statusCode,
          code: serverCode,
        );
      }
      return parsed;
    } on SyncClientException {
      rethrow;
    } on DomainValidationException {
      rethrow;
    } on TimeoutException {
      throw const SyncClientException(
        'Koneksi ke server sync timeout setelah 15 detik.',
      );
    } on SocketException catch (e) {
      throw SyncClientException(
        'Gagal terhubung ke server sync: ${e.message}',
      );
    } on HttpException catch (e) {
      throw SyncClientException('Kesalahan HTTP client: ${e.message}');
    } on FormatException catch (e) {
      throw SyncClientException('Respons JSON server tidak valid: ${e.message}');
    } finally {
      client.close(force: true);
    }
  }
}
