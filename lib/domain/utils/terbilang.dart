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
  if (angka < 0) return 'minus ${terbilangIndonesia(-angka)}';
  return _convertPositive(angka).replaceAll(RegExp(r'\s+'), ' ').trim();
}

String _convertPositive(int n) {
  if (n < 12) return _satuanIndonesia[n];
  if (n < 20) return '${_satuanIndonesia[n - 10]} belas';
  if (n < 100) {
    final puluh = _satuanIndonesia[n ~/ 10];
    final sisa = n % 10;
    return sisa == 0 ? '$puluh puluh' : '$puluh puluh ${_satuanIndonesia[sisa]}';
  }
  if (n < 200) {
    final sisa = n - 100;
    return sisa == 0 ? 'seratus' : 'seratus ${_convertPositive(sisa)}';
  }
  if (n < 1000) {
    final ratus = _satuanIndonesia[n ~/ 100];
    final sisa = n % 100;
    return sisa == 0 ? '$ratus ratus' : '$ratus ratus ${_convertPositive(sisa)}';
  }
  if (n < 2000) {
    final sisa = n - 1000;
    return sisa == 0 ? 'seribu' : 'seribu ${_convertPositive(sisa)}';
  }
  if (n < 1000000) {
    final ribu = _convertPositive(n ~/ 1000);
    final sisa = n % 1000;
    return sisa == 0 ? '$ribu ribu' : '$ribu ribu ${_convertPositive(sisa)}';
  }
  if (n < 1000000000) {
    final juta = _convertPositive(n ~/ 1000000);
    final sisa = n % 1000000;
    return sisa == 0 ? '$juta juta' : '$juta juta ${_convertPositive(sisa)}';
  }
  if (n < 1000000000000) {
    final miliar = _convertPositive(n ~/ 1000000000);
    final sisa = n % 1000000000;
    return sisa == 0
        ? '$miliar miliar'
        : '$miliar miliar ${_convertPositive(sisa)}';
  }
  final triliun = _convertPositive(n ~/ 1000000000000);
  final sisa = n % 1000000000000;
  return sisa == 0
      ? '$triliun triliun'
      : '$triliun triliun ${_convertPositive(sisa)}';
}
