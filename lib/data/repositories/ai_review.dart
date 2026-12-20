import 'package:flutter/foundation.dart' show mapEquals;
import 'package:sqflite/sqflite.dart';
import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../services/gemini_foto_service.dart';
import 'fase4_db_helper.dart';
import 'pengguna_repository.dart';

class AiReview {
  AiReview(this.access, AiDraft draft, Fields values)
      : source = AiDraft(
          Map.unmodifiable(draft.fields),
          List.unmodifiable(draft.items.map((row) => Map<String, String>.unmodifiable(row))),
          captureId: draft.captureId,
        ),
        checked = Map.unmodifiable(values);
  final AksesLaporan access;
  final AiDraft source;
  final Fields checked;

  static void requireForPhoto(AiDraft? source, AiReview? review) {
    if (source == null && review == null) return;
    if (source == null || (source.captureId?.trim().isEmpty ?? true) ||
        source.fields.values.every((value) => value.trim().isEmpty) ||
        review == null || review.checked.isEmpty ||
        review.checked.values.every((value) => value.trim().isEmpty)) {
      throw const AuthorizationException('Konfirmasi apoteker belum lengkap.');
    }
    final original = review.source;
    if (source.captureId != original.captureId ||
        !mapEquals(source.fields, original.fields) ||
        source.items.length != original.items.length ||
        !Iterable<int>.generate(source.items.length).every(
          (i) => mapEquals(source.items[i], original.items[i]),
        )) {
      throw const AuthorizationException('Draf foto ini belum diverifikasi apoteker.');
    }
  }

  static Fields productValues(Obat obat, List<SatuanObat> units) => {
    'SKU': obat.kodeSku.trim(),
    'Nama': obat.namaObat.trim(),
    'Zat aktif': obat.zatAktif?.trim() ?? '',
    'NIE (cek manual BPOM)': obat.nieBpom?.trim() ?? '',
    'Kekuatan': obat.kekuatan?.trim() ?? '',
    'Bentuk': obat.bentukSediaan?.trim() ?? '',
    'Pabrik': obat.pabrikPrinsipal?.trim() ?? '',
    'Golongan': obat.golonganObat.label,
    'Wajib resep': obat.wajibResep ? 'Ya' : 'Tidak',
    'Status terkendali / SP': obat.jenisSp.label,
    'Suhu': obat.kondisiSuhu.name,
    'OWA': obat.isOwa ? 'Ya' : 'Tidak',
    'Batas OWA': obat.isOwa ? (obat.batasMaksOwa?.toString() ?? '') : '',
    'LASA': obat.isLasa ? 'Ya' : 'Tidak',
    'Satuan dasar': obat.satuanDasar.trim(),
    'Status Penjualan': obat.statusDijual ? 'Dijual' : 'Tidak Dijual',
    'Stok Minimal': '${obat.stokMinimal}',
    'Harga jual dasar': '${obat.hargaJualDasar}',
    'Harga beli': '${obat.hargaBeliReferensi}',
    for (final s in units) ...{
      'Kemasan ${s.namaSatuan.trim()}': '${s.faktorKeDasar} ${obat.satuanDasar.trim()}, Rp${s.hargaJual}',
      'Barcode ${s.namaSatuan.trim()}': s.barcode?.trim() ?? '',
      'Peran satuan ${s.namaSatuan.trim()}': [
        if (s.isSatuanDasar) 'dasar',
        if (s.isSatuanBeliDefault) 'utama beli',
        if (s.isSatuanJualDefault) 'utama jual',
      ].join(', '),
    },
  };

  void requireProduct(Obat obat, List<SatuanObat> units) {
    if (source.items.isNotEmpty || !mapEquals(checked, productValues(obat, units))) {
      throw const AuthorizationException('Konfirmasi obat tidak lengkap atau nilai berubah. Periksa ulang.');
    }
  }

  Future<void> record(Database db, Transaction txn, String entity, String id, DateTime now) async {
    final user = await access.aktorBerwenang(db, AksiRbac.siapkanEtiketStokEntri, executor: txn);
    if (!user.peran.isApoteker || !user.hasValidSipaOn(now)) {
      throw const AuthorizationException('Perlu apoteker dengan SIPA aktif.');
    }
    final entry = await insertAuditApotekInTxn(txn, now: now, aktor: user,
      aksi: 'verifikasi_foto', entitas: entity, entitasId: id, enqueueOutbox: false,
      detail: {'model': GeminiFotoService.model, 'sesi': source.captureId, 'asli': source.fields, 'baris': source.items, 'konfirmasi': checked});
    if (entry == null) throw const DomainValidationException('Audit tidak tersedia.');
  }
}
