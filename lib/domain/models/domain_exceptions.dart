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
