import 'dart:typed_data';

enum AiDraftKind { produk, faktur }

typedef Fields = Map<String, String>;

class AiDraft {
  const AiDraft(this.fields, this.items, {this.captureId});
  final String? captureId;
  final Fields fields;
  final List<Fields> items;
  static const produk = ['namaObat', 'zatAktif', 'kekuatan', 'bentukSediaan', 'kemasan', 'nieBpom', 'pabrikPrinsipal'];
  static const faktur = ['supplierNama', 'nomorFaktur', 'tanggalFaktur', 'diskonFaktur', 'jumlahBaris', 'totalFaktur'];
  static const baris = [...produk, 'nomorBatch', 'tanggalEd', 'qtyBeli', 'qtyBonus', 'hargaSatuan', 'diskonItem', 'ppnItem'];

  factory AiDraft.parse(AiDraftKind kind, Object? data, {String? captureId}) {
    Fields extract(Object? source, List<String> keys) {
      if (source is! Map<String, dynamic>) throw const FormatException();
      final out = <String, String>{};
      for (final key in keys) {
        final value = source[key];
        if (value == null) continue;
        if (value is! String && value is! int) throw const FormatException();
        final text = value.toString().trim();
        if (text.length > 120 || text.contains(RegExp(r'[\x00-\x1f]'))) {
          throw const FormatException();
        }
        if (text.isNotEmpty) out[key] = text;
      }
      if (out.isEmpty) throw const FormatException();
      return Map.unmodifiable(out);
    }
    if (kind == AiDraftKind.produk) return AiDraft(extract(data, produk), const [], captureId: captureId);
    final header = extract(data, faktur);
    final rows = (data as Map)['items'];
    if (rows is! List || rows.isEmpty || rows.length > 100) throw const FormatException();
    return AiDraft(header, List.unmodifiable(rows.map((row) => extract(row, baris))), captureId: captureId);
  }
}

class AiUnavailableException implements Exception {
  const AiUnavailableException(this.reason);
  final String reason;
}

abstract interface class FotoReader {
  Future<AiDraft> read(AiDraftKind kind, Uint8List png, String key);
}

class GeminiFotoService implements FotoReader {
  static const model = 'gemini-3.1-flash-lite';
  static const blokir = 'Unggahan foto dinonaktifkan sementara. Isi data secara manual.';

  @override
  Future<AiDraft> read(AiDraftKind kind, Uint8List png, String key) async {
    throw const AiUnavailableException(blokir);
  }
}
