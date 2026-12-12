import 'obat.dart';

/// Satu item daftar belanja (defecta) hasil perbandingan stok layak jual
/// terhadap stok minimal per obat. Deterministik: data sama pada hari yang
/// sama selalu menghasilkan daftar, urutan, dan qty usul yang sama.
class DefectaItem {
  const DefectaItem({
    required this.obat,
    required this.satuanDasar,
    required this.stokLayakJual,
    required this.stokMinimal,
    required this.qtyUsul,
    this.namaRak,
    this.rakTerkunci = true,
  });

  final Obat obat;
  final SatuanObat satuanDasar;
  final int stokLayakJual;
  final int stokMinimal;

  /// Kekurangan terhadap stok minimal dalam satuan dasar, selalu > 0.
  final int qtyUsul;

  /// Nama rak tempat obat tersimpan (null bila belum ditentukan).
  final String? namaRak;

  /// False bila obat NPP berada di rak biasa/tanpa rak. UI menampilkan
  /// peringatan "perlu dirapikan" tanpa memblokir pembuatan SP.
  final bool rakTerkunci;
}
