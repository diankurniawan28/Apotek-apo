import '../enums/kasir_enums.dart';
import '../models/domain_exceptions.dart';
import 'rupiah.dart';

class RingkasanPembayaran {
  const RingkasanPembayaran({
    required this.subtotal,
    required this.diskonNota,
    required this.pajakNominal,
    this.tuslahEmbalase = 0,
    required this.pembulatanNominal,
    required this.totalBayar,
    required this.nominalDiterima,
    required this.kembalian,
  });

  final int subtotal;
  final int diskonNota;
  final int pajakNominal;
  final int tuslahEmbalase;
  final int pembulatanNominal;
  final int totalBayar;
  final int nominalDiterima;
  final int kembalian;
}

int hitungPembulatanTunai({
  required int totalSebelumBulat,
  required MetodeBayar metodeBayar,
  required int kelipatan,
}) {
  if (metodeBayar != MetodeBayar.tunai ||
      kelipatan == 0 ||
      totalSebelumBulat <= 0) {
    return 0;
  }
  if (kelipatan != 100 && kelipatan != 500) {
    throw const DomainValidationException(
      'Kelipatan pembulatan tunai hanya mendukung 0, 100, atau 500.',
    );
  }
  final sisa = totalSebelumBulat % kelipatan;
  if (sisa == 0) return 0;
  if (sisa * 2 >= kelipatan) {
    return kelipatan - sisa;
  }
  // Jangan pernah membulatkan tagihan positif (> 0) menjadi Rp 0 (gratis).
  if (totalSebelumBulat - sisa <= 0) {
    return 0;
  }
  return -sisa;
}

RingkasanPembayaran hitungRingkasanPembayaran({
  required List<int> subtotalItems,
  required int diskonNota,
  required MetodeBayar metodeBayar,
  int? nominalDiterima,
  int kelipatanPembulatanTunai = 0,
  int pajakNominal = 0,
  int tuslahEmbalase = 0,
  bool pratinjau = false,
}) {
  if (subtotalItems.isEmpty) {
    throw const DomainValidationException('Keranjang penjualan tidak boleh kosong.');
  }
  var subtotal = 0;
  for (final sub in subtotalItems) {
    validateRupiah(sub, fieldName: 'Subtotal item');
    subtotal += sub;
  }
  validateRupiah(diskonNota, fieldName: 'Diskon nota');
  if (diskonNota > subtotal) {
    throw const DomainValidationException(
      'Diskon nota tidak boleh melebihi subtotal.',
    );
  }
  validateRupiah(pajakNominal, fieldName: 'Nominal pajak');
  validateRupiah(tuslahEmbalase, fieldName: 'Tuslah / embalase');

  final sebelumBulat = subtotal - diskonNota + pajakNominal + tuslahEmbalase;
  final pembulatan = hitungPembulatanTunai(
    totalSebelumBulat: sebelumBulat,
    metodeBayar: metodeBayar,
    kelipatan: kelipatanPembulatanTunai,
  );
  final totalBayar = sebelumBulat + pembulatan;
  if (totalBayar < 0) {
    throw const DomainValidationException('Total bayar tidak boleh negatif.');
  }

  late final int diterimaFinal;
  late final int kembalianFinal;

  if (pratinjau) {
    diterimaFinal = totalBayar;
    kembalianFinal = 0;
  } else if (metodeBayar == MetodeBayar.tunai) {
    if (nominalDiterima == null) {
      throw const DomainValidationException(
        'Nominal uang tunai diterima wajib diisi.',
      );
    }
    validateRupiah(nominalDiterima, fieldName: 'Nominal diterima');
    if (nominalDiterima < totalBayar) {
      throw const DomainValidationException(
        'Nominal uang tunai diterima kurang dari total bayar.',
      );
    }
    diterimaFinal = nominalDiterima;
    kembalianFinal = nominalDiterima - totalBayar;
  } else {
    final received = nominalDiterima ?? totalBayar;
    validateRupiah(received, fieldName: 'Nominal diterima');
    if (received < totalBayar) {
      throw const DomainValidationException(
        'Nominal pembayaran non-tunai kurang dari total bayar.',
      );
    }
    if (received > totalBayar) {
      throw const DomainValidationException(
        'Nominal pembayaran non-tunai tidak boleh melebihi total bayar.',
      );
    }
    diterimaFinal = received;
    kembalianFinal = 0;
  }

  return RingkasanPembayaran(
    subtotal: subtotal,
    diskonNota: diskonNota,
    pajakNominal: pajakNominal,
    tuslahEmbalase: tuslahEmbalase,
    pembulatanNominal: pembulatan,
    totalBayar: totalBayar,
    nominalDiterima: diterimaFinal,
    kembalian: kembalianFinal,
  );
}

/// PPN keluaran dari harga jual yang sudah termasuk PPN, dengan tarif yang
/// sama dengan sisi pembelian (11%). PPN = pembulatan ke Rupiah terdekat dari
/// `total x tarif / (100 + tarif)`; DPP = total - PPN.
int hitungPpnKeluaranDariHargaTermasukPpn(int totalTermasukPpn) {
  validateRupiah(totalTermasukPpn, fieldName: 'Harga termasuk PPN');
  const tarifPersen = 11;
  const penyebut = 100 + tarifPersen;
  final pembilang =
      BigInt.from(totalTermasukPpn) * BigInt.from(tarifPersen);
  // Pembulatan ke terdekat: floor((2p + q) / 2q) == round(p / q) untuk p, q > 0.
  return ((pembilang * BigInt.two + BigInt.from(penyebut)) ~/
          BigInt.from(penyebut * 2))
      .toInt();
}
