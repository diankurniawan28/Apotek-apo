import '../enums/farmasi_enums.dart';
import '../models/domain_exceptions.dart';
import '../models/obat.dart';
import 'rupiah.dart';

bool isKerasOotOverrideWarning(Obat obat) {
  return obat.golonganObat == GolonganObat.keras &&
      obat.jenisSp == JenisSp.oot &&
      !obat.wajibResep;
}

void validateObatDanSatuan({
  required Obat obat,
  required List<SatuanObat> satuanList,
}) {
  if (obat.kodeSku.trim().isEmpty) {
    throw const DomainValidationException('Kode SKU obat wajib diisi.');
  }
  if (obat.namaObat.trim().isEmpty) {
    throw const DomainValidationException('Nama obat wajib diisi.');
  }
  if (obat.satuanDasar.trim().isEmpty) {
    throw const DomainValidationException('Satuan dasar obat wajib dipilih.');
  }

  validateRupiah(obat.hargaJualDasar, fieldName: 'Harga jual dasar');
  validateRupiah(obat.hargaBeliReferensi, fieldName: 'Harga beli referensi');

  if (obat.stokMinimal < 0) {
    throw const DomainValidationException('Stok minimal tidak boleh negatif.');
  }

  if (obat.golonganObat.isNpp) {
    if (!obat.wajibResep) {
      throw const DomainValidationException(
        'Obat Narkotika dan Psikotropika wajib memerlukan resep.',
      );
    }
    if (!obat.lemariKhususNpp) {
      throw const DomainValidationException(
        'Obat Narkotika dan Psikotropika wajib disimpan di lemari khusus NPP.',
      );
    }
    if (obat.jenisSp != obat.golonganObat.defaultJenisSp) {
      throw const DomainValidationException(
        'Jenis SP untuk Narkotika dan Psikotropika harus sinkron dengan golongannya.',
      );
    }
    if (obat.isOwa) {
      throw const DomainValidationException(
        'Obat Narkotika dan Psikotropika tidak dapat ditandai sebagai OWA.',
      );
    }
  } else {
    if (obat.jenisSp == JenisSp.narkotika ||
        obat.jenisSp == JenisSp.psikotropika) {
      throw const DomainValidationException(
        'Jenis SP Narkotika/Psikotropika hanya boleh untuk golongan NPP.',
      );
    }
  }

  // Register NPP (Pasal 86): master obat terkendali wajib menyimpan identitas
  // sediaan agar snapshot mutasi memiliki nama, bentuk sediaan, dan kekuatan.
  final wajibIdentitasNpp =
      obat.golonganObat.isNpp || obat.jenisSp == JenisSp.prekursor;
  if (wajibIdentitasNpp) {
    if ((obat.bentukSediaan ?? '').trim().isEmpty) {
      throw const DomainValidationException(
        'Bentuk sediaan wajib diisi untuk Narkotika/Psikotropika/Prekursor (Register NPP).',
      );
    }
    if ((obat.kekuatan ?? '').trim().isEmpty) {
      throw const DomainValidationException(
        'Kekuatan wajib diisi untuk Narkotika/Psikotropika/Prekursor (Register NPP).',
      );
    }
  }

  if (obat.isOwa) {
    if (obat.golonganObat != GolonganObat.keras) {
      throw const DomainValidationException(
        'Status OWA hanya diperbolehkan untuk golongan Obat Keras.',
      );
    }
    if (obat.jenisSp != JenisSp.reguler) {
      throw const DomainValidationException(
        'Obat dengan jenis SP Prekursor, OOT, Psikotropika, atau Narkotika tidak dapat ditandai sebagai OWA.',
      );
    }
    if (obat.wajibResep) {
      throw const DomainValidationException(
        'Status Wajib Resep dan OWA bersifat saling meniadakan (mutual-exclusive). Nonaktifkan Wajib Resep untuk menandai OWA.',
      );
    }
    if (obat.batasMaksOwa == null || obat.batasMaksOwa! <= 0) {
      throw const DomainValidationException(
        'Batas maksimal OWA wajib diisi (> 0) untuk obat OWA.',
      );
    }
  }

  if (obat.statusReturPbf == StatusReturPbf.batasHari) {
    if (obat.batasReturEdHari == null || obat.batasReturEdHari! <= 0) {
      throw const DomainValidationException(
        'Batas hari retur sebelum ED wajib diisi (> 0) saat status retur batas hari.',
      );
    }
  }

  if (satuanList.isEmpty) {
    throw const DomainValidationException(
      'Obat wajib memiliki minimal satu satuan dasar.',
    );
  }

  var dasarCount = 0;
  final seenNames = <String>{};
  final seenBarcodes = <String>{};

  for (final satuan in satuanList) {
    final namaTrim = satuan.namaSatuan.trim();
    if (namaTrim.isEmpty) {
      throw const DomainValidationException('Nama satuan tidak boleh kosong.');
    }
    final namaKey = namaTrim.toLowerCase();
    if (!seenNames.add(namaKey)) {
      throw DomainValidationException(
        'Nama satuan "$namaTrim" duplikat pada obat ini.',
      );
    }
    if (satuan.faktorKeDasar < 1) {
      throw DomainValidationException(
        'Faktor konversi satuan "$namaTrim" minimal 1.',
      );
    }
    validateRupiah(
      satuan.hargaJual,
      fieldName: 'Harga jual satuan $namaTrim',
    );
    if (satuan.isSatuanDasar) {
      dasarCount++;
      if (satuan.faktorKeDasar != 1) {
        throw const DomainValidationException(
          'Satuan dasar wajib memiliki faktor konversi 1.',
        );
      }
      if (namaTrim.toLowerCase() != obat.satuanDasar.trim().toLowerCase()) {
        throw const DomainValidationException(
          'Nama satuan dasar pada daftar satuan harus sama dengan satuan dasar obat.',
        );
      }
    }
    final barcode = satuan.barcode?.trim();
    if (barcode != null && barcode.isNotEmpty) {
      if (!seenBarcodes.add(barcode)) {
        throw DuplicateBarcodeException(
          'Barcode "$barcode" duplikat di dalam daftar satuan.',
        );
      }
    }
  }

  if (dasarCount != 1) {
    throw const DomainValidationException(
      'Setiap obat wajib memiliki tepat satu satuan dasar.',
    );
  }
}
