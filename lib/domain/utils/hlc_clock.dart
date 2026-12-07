class HlcTimestamp implements Comparable<HlcTimestamp> {
  const HlcTimestamp({
    required this.ms,
    required this.counter,
    required this.nodeCode,
  });

  final int ms;
  final int counter;
  final String nodeCode;

  String format() {
    final safeMs = ms < 0 ? 0 : ms;
    final safeCounter = counter.clamp(0, 9999);
    final safeNode = HlcClock.sanitizeDeviceCode(nodeCode);
    return '${safeMs.toString().padLeft(13, '0')}-'
        '${safeCounter.toString().padLeft(4, '0')}-$safeNode';
  }

  @override
  int compareTo(HlcTimestamp other) => format().compareTo(other.format());

  static HlcTimestamp? tryParse(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    final match = RegExp(r'^(\d+)-(\d{1,4})-([A-Za-z0-9]{1,8})$')
        .firstMatch(trimmed);
    if (match == null) return null;
    final ms = int.tryParse(match.group(1)!);
    final counter = int.tryParse(match.group(2)!);
    if (ms == null || counter == null) return null;
    return HlcTimestamp(
      ms: ms,
      counter: counter,
      nodeCode: HlcClock.sanitizeDeviceCode(match.group(3)!),
    );
  }
}

class HlcClockState {
  const HlcClockState({
    required this.lastMs,
    required this.lastCounter,
    required this.hlc,
  });

  final int lastMs;
  final int lastCounter;
  final String hlc;
}

class HlcClock {
  static String sanitizeDeviceCode(String raw) {
    final cleaned = raw.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (cleaned.isEmpty) return 'A';
    return cleaned.length > 4 ? cleaned.substring(0, 4) : cleaned;
  }

  /// Menghasilkan HLC leksikografis berikutnya tanpa mundur walaupun jam HP bergeser.
  static HlcClockState nextLocal({
    required int lastMs,
    required int lastCounter,
    required int nowMs,
    required String deviceCode,
  }) {
    var nextMs = nowMs > lastMs ? nowMs : lastMs;
    var nextCounter = nowMs > lastMs ? 0 : lastCounter + 1;
    if (nextCounter > 9999) {
      nextMs += 1;
      nextCounter = 0;
    }
    final formatted = HlcTimestamp(
      ms: nextMs,
      counter: nextCounter,
      nodeCode: deviceCode,
    ).format();
    return HlcClockState(
      lastMs: nextMs,
      lastCounter: nextCounter,
      hlc: formatted,
    );
  }

  /// Menyerap HLC dari perangkat lain agar jam kausal lokal tidak kalah dari remote.
  static ({int lastMs, int lastCounter}) observeRemote({
    required int lastMs,
    required int lastCounter,
    required int nowMs,
    required String remoteHlc,
  }) {
    final remote = HlcTimestamp.tryParse(remoteHlc);
    if (remote == null) {
      final safeMs = nowMs > lastMs ? nowMs : lastMs;
      return (lastMs: safeMs, lastCounter: lastCounter);
    }

    var nextMs = nowMs;
    if (lastMs > nextMs) nextMs = lastMs;
    if (remote.ms > nextMs) nextMs = remote.ms;

    late int nextCounter;
    if (nextMs == lastMs && nextMs == remote.ms) {
      nextCounter =
          (lastCounter > remote.counter ? lastCounter : remote.counter) + 1;
    } else if (nextMs == lastMs) {
      nextCounter = lastCounter + 1;
    } else if (nextMs == remote.ms) {
      nextCounter = remote.counter + 1;
    } else {
      nextCounter = 0;
    }

    if (nextCounter > 9999) {
      nextMs += 1;
      nextCounter = 0;
    }
    return (lastMs: nextMs, lastCounter: nextCounter);
  }

  static int parseWaktuToEpochMs(
    String? raw, {
    int fallbackMs = 1700000000000,
  }) {
    if (raw == null || raw.trim().isEmpty) return fallbackMs;
    final trimmed = raw.trim();
    final naiveMatch = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?$',
    ).firstMatch(trimmed);
    if (naiveMatch != null) {
      final year = int.parse(naiveMatch.group(1)!);
      final month = int.parse(naiveMatch.group(2)!);
      final day = int.parse(naiveMatch.group(3)!);
      final hour = int.parse(naiveMatch.group(4)!);
      final minute = int.parse(naiveMatch.group(5)!);
      final second = int.parse(naiveMatch.group(6)!);
      final subRaw = naiveMatch.group(7);
      final ms = subRaw == null
          ? 0
          : int.parse(subRaw.padRight(3, '0').substring(0, 3));
      return DateTime(year, month, day, hour, minute, second, ms)
          .toUtc()
          .millisecondsSinceEpoch;
    }
    final parsed = DateTime.tryParse(trimmed);
    return parsed?.toUtc().millisecondsSinceEpoch ?? fallbackMs;
  }
}
