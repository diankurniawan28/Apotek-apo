import '../models/obat.dart';

typedef PilihanFoto = ({ObatSummary produk, SatuanObat satuan});

String _rapat(String? value) =>
    (value ?? '').toLowerCase().replaceAll(RegExp(r'\s+'), '');

String _nama(String? value) =>
    _rapat(value).replaceAll(RegExp(r'[-‐‑–]'), '');

Iterable<PilihanFoto> cocokkanFoto(
  Map<String, String> fields,
  Iterable<ObatSummary> katalog,
) sync* {
  final nama = _nama(fields['namaObat']);
  final nie = _rapat(fields['nieBpom']);
  if (nama.isEmpty && nie.isEmpty) return;

  bool sesuai(String key, String? lokal) {
    final nilai = _rapat(fields[key]);
    return nilai.isEmpty || nilai == _rapat(lokal);
  }

  final kemasan = _rapat(fields['kemasan']);
  for (final produk in katalog) {
    final o = produk.obat;
    if (!o.isAktif || !o.statusDijual ||
        (nama.isNotEmpty && nama != _nama(o.namaObat)) ||
        !sesuai('nieBpom', o.nieBpom) ||
        !sesuai('kekuatan', o.kekuatan) ||
        !sesuai('bentukSediaan', o.bentukSediaan) ||
        !sesuai('zatAktif', o.zatAktif) ||
        !sesuai('pabrikPrinsipal', o.pabrikPrinsipal)) {
      continue;
    }
    for (final satuan in produk.satuanList) {
      final unit = _rapat(satuan.namaSatuan);
      final isi = satuan.faktorKeDasar;
      if (kemasan.isEmpty || kemasan == unit ||
          kemasan == '$unit$isi' ||
          kemasan == '$unit$isi${_rapat(o.satuanDasar)}') {
        yield (produk: produk, satuan: satuan);
      }
    }
  }
}
