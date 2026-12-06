const List<String> _satuanIndonesia = <String>[
  '',
  'satu',
  'dua',
  'tiga',
  'empat',
  'lima',
  'enam',
  'tujuh',
  'delapan',
  'sembilan',
  'sepuluh',
  'sebelas',
];

String terbilangIndonesia(int angka) {
  if (angka == 0) return 'nol';
  final big = BigInt.from(angka);
  if (big.isNegative) {
    return 'minus ${_convertPositiveBig(big.abs()).replaceAll(RegExp(r'\s+'), ' ').trim()}';
  }
  return _convertPositiveBig(big).replaceAll(RegExp(r'\s+'), ' ').trim();
}

final BigInt _big12 = BigInt.from(12);
final BigInt _big20 = BigInt.from(20);
final BigInt _big100 = BigInt.from(100);
final BigInt _big200 = BigInt.from(200);
final BigInt _big1000 = BigInt.from(1000);
final BigInt _big2000 = BigInt.from(2000);
final BigInt _bigJuta = BigInt.from(1000000);
final BigInt _bigMiliar = BigInt.from(1000000000);
final BigInt _bigTriliun = BigInt.from(1000000000000);
final BigInt _bigKuadriliun = BigInt.parse('1000000000000000');

String _convertPositiveBig(BigInt n) {
  if (n < _big12) return _satuanIndonesia[n.toInt()];
  if (n < _big20) return '${_satuanIndonesia[(n - BigInt.from(10)).toInt()]} belas';
  if (n < _big100) {
    final puluh = _satuanIndonesia[(n ~/ BigInt.from(10)).toInt()];
    final sisa = (n % BigInt.from(10)).toInt();
    return sisa == 0 ? '$puluh puluh' : '$puluh puluh ${_satuanIndonesia[sisa]}';
  }
  if (n < _big200) {
    final sisa = n - _big100;
    return sisa == BigInt.zero
        ? 'seratus'
        : 'seratus ${_convertPositiveBig(sisa)}';
  }
  if (n < _big1000) {
    final ratus = _satuanIndonesia[(n ~/ _big100).toInt()];
    final sisa = n % _big100;
    return sisa == BigInt.zero
        ? '$ratus ratus'
        : '$ratus ratus ${_convertPositiveBig(sisa)}';
  }
  if (n < _big2000) {
    final sisa = n - _big1000;
    return sisa == BigInt.zero
        ? 'seribu'
        : 'seribu ${_convertPositiveBig(sisa)}';
  }
  if (n < _bigJuta) {
    final ribu = _convertPositiveBig(n ~/ _big1000);
    final sisa = n % _big1000;
    return sisa == BigInt.zero
        ? '$ribu ribu'
        : '$ribu ribu ${_convertPositiveBig(sisa)}';
  }
  if (n < _bigMiliar) {
    final juta = _convertPositiveBig(n ~/ _bigJuta);
    final sisa = n % _bigJuta;
    return sisa == BigInt.zero
        ? '$juta juta'
        : '$juta juta ${_convertPositiveBig(sisa)}';
  }
  if (n < _bigTriliun) {
    final miliar = _convertPositiveBig(n ~/ _bigMiliar);
    final sisa = n % _bigMiliar;
    return sisa == BigInt.zero
        ? '$miliar miliar'
        : '$miliar miliar ${_convertPositiveBig(sisa)}';
  }
  if (n < _bigKuadriliun) {
    final triliun = _convertPositiveBig(n ~/ _bigTriliun);
    final sisa = n % _bigTriliun;
    return sisa == BigInt.zero
        ? '$triliun triliun'
        : '$triliun triliun ${_convertPositiveBig(sisa)}';
  }
  final kuadriliun = _convertPositiveBig(n ~/ _bigKuadriliun);
  final sisa = n % _bigKuadriliun;
  return sisa == BigInt.zero
      ? '$kuadriliun kuadriliun'
      : '$kuadriliun kuadriliun ${_convertPositiveBig(sisa)}';
}
