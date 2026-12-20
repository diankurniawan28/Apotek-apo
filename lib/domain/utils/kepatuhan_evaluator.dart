import '../enums/farmasi_enums.dart';
import '../enums/kasir_enums.dart';
import '../models/domain_exceptions.dart';
import '../models/obat.dart';
import '../models/resep.dart';
import '../models/transaksi.dart';
import 'satuan_converter.dart';
import 'tanggal_ed_parser.dart';

class OwaExceedLimitInfo {
  const OwaExceedLimitInfo({
    required this.obat,
    required this.totalQtyDasar,
    required this.batasMaksOwa,
  });

  final Obat obat;
  final int totalQtyDasar;
  final int batasMaksOwa;
}

class EvaluasiKepatuhan {
  const EvaluasiKepatuhan({
    required this.kategori,
    required this.hasLasa,
    required this.hasColdChain,
    required this.hasNppOrOot,
    required this.totalQtyDasarPerObat,
    required this.lasaObatNames,
    required this.coldChainObatNames,
    required this.owaMelebihiBatas,
    this.owaTanpaBatas = const <Obat>[],
    this.hasPrekursorOotBt = false,
    this.hasOwaDalamBatas = false,
    this.hasKerasResep = false,
    this.hasNppOotKeras = false,
  });

  final KategoriKepatuhan kategori;
  final bool hasLasa;
  final bool hasColdChain;
  final bool hasNppOrOot;
  final Map<String, int> totalQtyDasarPerObat;
  final List<String> lasaObatNames;
  final List<String> coldChainObatNames;
  final List<OwaExceedLimitInfo> owaMelebihiBatas;
  final List<Obat> owaTanpaBatas;
  final bool hasPrekursorOotBt;
  final bool hasOwaDalamBatas;
  final bool hasKerasResep;
  final bool hasNppOotKeras;

  void validasiPenyerahanPenuh(Iterable<ResepItem> items, List<CartItemRequest> cart) {
    final diminta = <String, int>{};
    for (final item in items) {
      diminta[item.obatId] = (diminta[item.obatId] ?? 0) + item.qtyDasar;
    }
    if (diminta.isEmpty ||
        diminta.length != totalQtyDasarPerObat.length ||
        diminta.entries.any((e) => totalQtyDasarPerObat[e.key] != e.value)) {
      throw const DomainValidationException(
        'Obat atau jumlah satuan dasar tidak sesuai resep. '
        'Periksa isi kemasan dan perbaiki keranjang atau muat ulang resep. '
        'Proses obat tambahan pada nota terpisah.',
      );
    }
    final racikan = <(String, String), int>{};
    for (final item in items.where((r) => r.isRacikan)) {
      final key = (item.obatId, item.satuanId);
      racikan[key] = (racikan[key] ?? 0) + item.qtyDasar;
    }
    for (final entry in racikan.entries) {
      final cocok = cart.where((r) => (r.obat.id, r.satuan.id) == entry.key);
      if (cocok.length != 1 ||
          entry.value % cocok.single.satuan.faktorKeDasar != 0 ||
          cocok.single.qtyInput * cocok.single.satuan.faktorKeDasar < entry.value) {
        throw const DomainValidationException(
          'Jumlah atau satuan racikan berubah. Muat ulang resep sebelum membayar.',
        );
      }
    }
  }

  bool get requiresFullOwaResep =>
      owaMelebihiBatas.isNotEmpty || owaTanpaBatas.isNotEmpty;

  bool get requiresResep =>
      hasNppOotKeras ||
      hasKerasResep ||
      kategori == KategoriKepatuhan.nppOotKeras ||
      kategori == KategoriKepatuhan.kerasResep;

  bool get requiresPrekursorOotBtCheck =>
      hasPrekursorOotBt || kategori == KategoriKepatuhan.prekursorOotBt;

  bool get requiresOwaCheck =>
      hasOwaDalamBatas || kategori == KategoriKepatuhan.owa;

  bool get requiresNppOotKerasCheck =>
      hasNppOotKeras || kategori == KategoriKepatuhan.nppOotKeras;
}

EvaluasiKepatuhan evaluasiKepatuhanKeranjang(List<CartItemRequest> items) {
  final obatById = <String, Obat>{};
  final qtyDasarByObat = <String, int>{};

  for (final item in items) {
    final qtyDasar = konversiKeSatuanDasar(
      qtyInput: item.qtyInput,
      faktorKeDasar: item.satuan.faktorKeDasar,
    );
    obatById[item.obat.id] = item.obat;
    qtyDasarByObat[item.obat.id] =
        (qtyDasarByObat[item.obat.id] ?? 0) + qtyDasar;
  }

  var highest = KategoriKepatuhan.reguler;
  final lasaNames = <String>[];
  final coldChainNames = <String>[];
  final owaExceeded = <OwaExceedLimitInfo>[];
  final owaNoLimit = <Obat>[];
  var hasNppOrOot = false;
  var hasPrekursorOotBt = false;
  var hasOwaDalamBatas = false;
  var hasKerasResep = false;
  var hasNppOotKeras = false;

  void upgradeTo(KategoriKepatuhan candidate) {
    if (candidate.severity > highest.severity) {
      highest = candidate;
    }
  }

  for (final entry in obatById.entries) {
    final obat = entry.value;
    final totalQty = qtyDasarByObat[entry.key]!;

    if (obat.isLasa) {
      lasaNames.add(obat.namaObat);
    }
    if (obat.kondisiSuhu == KondisiSuhu.dinginKulkas ||
        obat.kondisiSuhu == KondisiSuhu.beku) {
      coldChainNames.add(obat.namaObat);
    }
    if (obat.golonganObat.isNpp ||
        obat.jenisSp == JenisSp.oot ||
        obat.jenisSp == JenisSp.narkotika ||
        obat.jenisSp == JenisSp.psikotropika) {
      hasNppOrOot = true;
    }

    final kategoriObat = _evaluasiObatTunggal(
      obat: obat,
      totalQtyDasar: totalQty,
      owaExceededOut: owaExceeded,
      owaTanpaBatasOut: owaNoLimit,
    );
    switch (kategoriObat) {
      case KategoriKepatuhan.nppOotKeras:
        hasNppOotKeras = true;
      case KategoriKepatuhan.kerasResep:
        hasKerasResep = true;
      case KategoriKepatuhan.prekursorOotBt:
        hasPrekursorOotBt = true;
      case KategoriKepatuhan.owa:
        hasOwaDalamBatas = true;
      case KategoriKepatuhan.reguler:
        break;
    }
    upgradeTo(kategoriObat);
  }

  return EvaluasiKepatuhan(
    kategori: highest,
    hasLasa: lasaNames.isNotEmpty,
    hasColdChain: coldChainNames.isNotEmpty,
    hasNppOrOot: hasNppOrOot,
    totalQtyDasarPerObat: qtyDasarByObat,
    lasaObatNames: lasaNames,
    coldChainObatNames: coldChainNames,
    owaMelebihiBatas: owaExceeded,
    owaTanpaBatas: owaNoLimit,
    hasPrekursorOotBt: hasPrekursorOotBt,
    hasOwaDalamBatas: hasOwaDalamBatas,
    hasKerasResep: hasKerasResep,
    hasNppOotKeras: hasNppOotKeras,
  );
}

KategoriKepatuhan _evaluasiObatTunggal({
  required Obat obat,
  required int totalQtyDasar,
  required List<OwaExceedLimitInfo> owaExceededOut,
  required List<Obat> owaTanpaBatasOut,
}) {
  // 1. NPP (narkotika/psikotropika) & OOT golongan keras.
  if (obat.golonganObat.isNpp ||
      (obat.jenisSp == JenisSp.oot &&
          obat.golonganObat == GolonganObat.keras)) {
    return KategoriKepatuhan.nppOotKeras;
  }

  // 2. Fail-safe OWA tanpa batas, Prekursor Golongan Keras, OWA melebihi batas, atau Keras non-OWA.
  if (obat.isOwa && (obat.batasMaksOwa == null || obat.batasMaksOwa! <= 0)) {
    owaTanpaBatasOut.add(obat);
    return KategoriKepatuhan.kerasResep;
  }
  if (obat.jenisSp == JenisSp.prekursor &&
      obat.golonganObat == GolonganObat.keras) {
    return KategoriKepatuhan.kerasResep;
  }
  if (obat.isOwa &&
      obat.batasMaksOwa != null &&
      totalQtyDasar > obat.batasMaksOwa!) {
    owaExceededOut.add(
      OwaExceedLimitInfo(
        obat: obat,
        totalQtyDasar: totalQtyDasar,
        batasMaksOwa: obat.batasMaksOwa!,
      ),
    );
    return KategoriKepatuhan.kerasResep;
  }
  if (obat.golonganObat == GolonganObat.keras && !obat.isOwa) {
    return KategoriKepatuhan.kerasResep;
  }
  if (obat.wajibResep && !obat.isOwa) {
    return KategoriKepatuhan.kerasResep;
  }

  // 3. OOT & Prekursor Bebas Terbatas / non-keras.
  if (obat.jenisSp == JenisSp.oot || obat.jenisSp == JenisSp.prekursor) {
    return KategoriKepatuhan.prekursorOotBt;
  }

  // 4. Obat OWA dalam batas maksimal.
  if (obat.isOwa) {
    return KategoriKepatuhan.owa;
  }

  // 5. Reguler.
  return KategoriKepatuhan.reguler;
}

void validateTanggalResep(String raw, {DateTime? hariIni}) {
  final trimmed = raw.trim();
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(trimmed)) {
    throw const DomainValidationException(
      'Format tanggal resep harus YYYY-MM-DD yang valid.',
    );
  }
  final parsedIso = parseTanggalEd(trimmed);
  final resepDate = parseIsoDateUtc(parsedIso);
  final now = hariIni ?? DateTime.now();
  final todayUtc = DateTime.utc(now.year, now.month, now.day);
  if (resepDate.isAfter(todayUtc)) {
    throw const DomainValidationException(
      'Tanggal resep tidak boleh melebihi tanggal hari ini.',
    );
  }
}

void validateInfoFarmasi({
  required EvaluasiKepatuhan evaluasi,
  required InfoFarmasiInput input,
  DateTime? hariIni,
}) {
  String clean(String? v) => (v ?? '').trim();

  final needNppOotKeras = evaluasi.requiresNppOotKerasCheck;
  final needResep = evaluasi.requiresResep;
  final needPrekursorBt = evaluasi.requiresPrekursorOotBtCheck;
  final needOwa = evaluasi.requiresOwaCheck;

  if (needResep) {
    final labelKategori = needNppOotKeras
        ? 'obat NPP / OOT Keras'
        : 'Obat Keras / Resep Dokter';
    if (clean(input.noResep).isEmpty) {
      throw DomainValidationException(
        'Nomor resep / kode arsip resep wajib diisi untuk $labelKategori.',
      );
    }
    if (clean(input.tanggalResep).isEmpty) {
      throw DomainValidationException(
        'Tanggal resep wajib diisi untuk $labelKategori.',
      );
    }
    validateTanggalResep(clean(input.tanggalResep), hariIni: hariIni);
    if (clean(input.namaDokter).isEmpty) {
      throw DomainValidationException(
        'Nama dokter wajib diisi untuk $labelKategori.',
      );
    }
    if (clean(input.sipDokter).isEmpty) {
      throw DomainValidationException(
        'Nomor SIP dokter wajib diisi untuk $labelKategori (PerBPOM 5/2026).',
      );
    }
    if (clean(input.namaPasien).isEmpty) {
      throw DomainValidationException(
        'Nama pasien wajib diisi untuk $labelKategori.',
      );
    }
    if (needNppOotKeras && clean(input.alamatPasien).isEmpty) {
      throw const DomainValidationException(
        'Alamat pasien wajib diisi untuk obat NPP / OOT Keras.',
      );
    }
    if (!input.itemJumlahSesuaiResep) {
      throw DomainValidationException(
        'Centang skrining kesesuaian obat, kekuatan, dosis, dan jumlah resep wajib dikonfirmasi untuk $labelKategori.',
      );
    }
    if (!input.verifikasiResepAsli) {
      throw DomainValidationException(
        'Centang verifikasi "Resep asli diterima & diverifikasi Apoteker" wajib dikonfirmasi untuk $labelKategori.',
      );
    }
  }

  if (needPrekursorBt) {
    if (clean(input.namaPasien).isEmpty) {
      throw const DomainValidationException(
        'Nama pembeli / pasien wajib diisi untuk Prekursor / OOT Bebas Terbatas.',
      );
    }
    final buktiIdentitas = clean(input.verifikasiIdentitas18).isNotEmpty
        ? clean(input.verifikasiIdentitas18)
        : clean(input.noIdentitasPembeli);
    if (buktiIdentitas.isEmpty) {
      throw const DomainValidationException(
        'Verifikasi bukti identitas pembeli usia >= 18 tahun (KTP/SIM) wajib diisi untuk Prekursor / OOT Bebas Terbatas (PerBPOM 5/2026 butir 4.48).',
      );
    }
    if (!input.konfirmasiUsia18Wajar) {
      throw const DomainValidationException(
        'Centang konfirmasi usia >= 18 tahun & jumlah wajar wajib disetujui untuk Prekursor / OOT Bebas Terbatas.',
      );
    }
  }

  if (needOwa) {
    if (clean(input.namaPasien).isEmpty) {
      throw const DomainValidationException(
        'Nama pasien wajib diisi untuk penyerahan Obat Wajib Apotek (OWA).',
      );
    }
    if (!input.konfirmasiEdukasiOwa) {
      throw const DomainValidationException(
        'Centang konfirmasi edukasi/konseling OWA wajib disetujui.',
      );
    }
  }

  if (evaluasi.hasLasa && !input.konfirmasiCekLasa) {
    throw const DomainValidationException(
      'Item LASA terdeteksi: wajib centang cek ganda nama, kekuatan, dan bentuk sediaan.',
    );
  }
}
