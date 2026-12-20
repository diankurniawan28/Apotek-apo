import 'package:flutter/foundation.dart' show mapEquals;
import 'package:sqflite/sqflite.dart';
import '../../domain/enums/fase4_enums.dart';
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
    if (review == null || review.checked.isEmpty ||
        review.checked.values.every((value) => value.trim().isEmpty)) {
      throw const AuthorizationException('Konfirmasi apoteker belum lengkap.');
    }
    if (source == null) return;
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

  Future<void> record(Database db, Transaction txn, String entity, String id, DateTime now) async {
    final user = await access.aktorBerwenang(db, AksiRbac.siapkanEtiketStokEntri, executor: txn);
    if (!user.peran.isApoteker || !user.hasValidSipaOn(now)) {
      throw const AuthorizationException('Perlu apoteker dengan SIPA aktif.');
    }
    final entry = await insertAuditApotekInTxn(txn, now: now, aktor: user,
      aksi: 'verifikasi_foto', entitas: entity, entitasId: id, enqueueOutbox: false,
      detail: {'model': GeminiFotoService.model, 'asli': source.fields, 'baris': source.items, 'konfirmasi': checked});
    if (entry == null) throw const DomainValidationException('Audit tidak tersedia.');
  }
}
