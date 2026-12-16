class DomainValidationException implements Exception {
  const DomainValidationException(this.message);

  final String message;

  @override
  String toString() => message;
}

class InsufficientStockException implements Exception {
  const InsufficientStockException(this.message);

  final String message;

  @override
  String toString() => message;
}

class DuplicateBarcodeException implements Exception {
  const DuplicateBarcodeException(this.message);

  final String message;

  @override
  String toString() => message;
}

class BatchStatusException implements Exception {
  const BatchStatusException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AuthorizationException extends DomainValidationException {
  const AuthorizationException(super.message);
}


class BuktiBankKonsinyasiSamaException extends DomainValidationException {
  const BuktiBankKonsinyasiSamaException() : super(
    'Nomor bukti bank sudah tercatat untuk penitip ini. Cocokkan mutasi bank. '
    'Simpan untuk APJ jika pembayaran ini masih perlu diperiksa. '
    'Saldo dan buku bank baru berubah setelah APJ mengesahkan pembayaran.',
  );
}

class TagihanSwamedikasiBerubah extends DomainValidationException {
  const TagihanSwamedikasiBerubah()
      : super('Harga atau pembulatan berubah. Periksa total dan konfirmasi pembayaran kembali.');
}

class KodePermintaanSwamedikasiBentrok extends DomainValidationException {
  const KodePermintaanSwamedikasiBentrok()
      : super('Kode permintaan sudah digunakan. Pilih Buka permintaan untuk mencoba lagi.');
}
