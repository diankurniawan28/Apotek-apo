import '../enums/farmasi_enums.dart';
import '../enums/kasir_enums.dart';
import '../models/domain_exceptions.dart';
import '../models/obat.dart';
import '../models/transaksi.dart';
import 'satuan_converter.dart';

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

  bool get requiresFullOwaResep =>
      owaMelebihiBatas.isNotEmpty || owaTanpaBatas.isNotEmpty;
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
  if (obat.isOwa && obat.batasMaksOwa != null && totalQtyDasar > obat.batasMaksOwa!) {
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

void validateInfoFarmasi({
  required EvaluasiKepatuhan evaluasi,
  required InfoFarmasiInput input,
}) {
  String clean(String? v) => (v ?? '').trim();

  switch (evaluasi.kategori) {
    case KategoriKepatuhan.nppOotKeras:
      if (clean(input.noResep).isEmpty) {
        throw const DomainValidationException(
          'Nomor resep wajib diisi untuk obat NPP / OOT Keras.',
        );
      }
      if (clean(input.tanggalResep).isEmpty) {
        throw const DomainValidationException(
          'Tanggal resep wajib diisi untuk obat NPP / OOT Keras.',
        );
      }
      if (clean(input.namaDokter).isEmpty) {
        throw const DomainValidationException(
          'Nama dokter wajib diisi untuk obat NPP / OOT Keras.',
        );
      }
      if (clean(input.namaPasien).isEmpty) {
        throw const DomainValidationException(
          'Nama pasien wajib diisi untuk obat NPP / OOT Keras.',
        );
      }
      if (clean(input.alamatPasien).isEmpty) {
        throw const DomainValidationException(
          'Alamat pasien wajib diisi untuk obat NPP / OOT Keras.',
        );
      }
      if (evaluasi.requiresFullOwaResep && !input.itemJumlahSesuaiResep) {
        throw const DomainValidationException(
          'Konfirmasi bahwa item dan jumlah sesuai resep wajib untuk OWA tanpa batas / melebihi batas.',
        );
      }
      if (!input.verifikasiResepAsli) {
        throw const DomainValidationException(
          'Centang verifikasi "Resep asli diterima & diverifikasi Apoteker" wajib dikonfirmasi.',
        );
      }
    case KategoriKepatuhan.kerasResep:
      final requiresFullOwaResep = evaluasi.requiresFullOwaResep;
      if (requiresFullOwaResep && clean(input.noResep).isEmpty) {
        throw const DomainValidationException(
          'Nomor resep wajib diisi untuk OWA yang melebihi batas atau belum memiliki batas maksimal OWA.',
        );
      }
      if (requiresFullOwaResep && clean(input.tanggalResep).isEmpty) {
        throw const DomainValidationException(
          'Tanggal resep wajib diisi untuk OWA yang melebihi batas atau belum memiliki batas maksimal OWA.',
        );
      }
      if (requiresFullOwaResep && clean(input.namaDokter).isEmpty) {
        throw const DomainValidationException(
          'Nama dokter wajib diisi untuk OWA yang melebihi batas atau belum memiliki batas maksimal OWA.',
        );
      }
      if (clean(input.namaPasien).isEmpty) {
        throw const DomainValidationException(
          'Nama pasien wajib diisi untuk obat keras / resep dokter.',
        );
      }
      if (requiresFullOwaResep && !input.itemJumlahSesuaiResep) {
        throw const DomainValidationException(
          'Konfirmasi bahwa item dan jumlah sesuai resep wajib untuk OWA yang melebihi batas atau belum memiliki batas maksimal OWA.',
        );
      }
      if (!input.verifikasiResepAsli) {
        throw const DomainValidationException(
          'Penjualan Obat Keras (atau OWA melebihi/tanpa batas) mewajibkan verifikasi resep asli oleh Apoteker.',
        );
      }
    case KategoriKepatuhan.prekursorOotBt:
      if (clean(input.namaPasien).isEmpty) {
        throw const DomainValidationException(
          'Nama pembeli / pasien wajib diisi untuk Prekursor / OOT Bebas Terbatas.',
        );
      }
      if (!input.konfirmasiUsia18Wajar) {
        throw const DomainValidationException(
          'Centang konfirmasi usia >= 18 tahun & jumlah wajar wajib disetujui.',
        );
      }
    case KategoriKepatuhan.owa:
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
    case KategoriKepatuhan.reguler:
      break;
  }

  if (evaluasi.hasLasa && !input.konfirmasiCekLasa) {
    throw const DomainValidationException(
      'Item LASA terdeteksi: wajib centang cek ganda nama, kekuatan, dan bentuk sediaan.',
    );
  }
}
