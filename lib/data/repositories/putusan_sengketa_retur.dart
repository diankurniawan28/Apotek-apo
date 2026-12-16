import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import '../../domain/enums/fase4_enums.dart';
import 'fase4_db_helper.dart';

const aksiPutusSengketa = 'putus_sengketa_retur_tunai';
const versiOtorisasiSengketa = 28;
const kBuktiPutusanSnapshot = 'penerimaan_putusan_apj_v1';

typedef KeputusanSengketa = ({
  String id,
  String? shiftId,
  String? shiftBuktiSinkron,
  bool buktiLuarShift,
  Set<String> menggantikan,
  bool historis,
});

Future<Map<String, List<KeputusanSengketa>>> bacaKeputusanSengketa(
  DatabaseExecutor db, {
  required bool batasi,
}) async {
  final rows = await db.rawQuery('''
    SELECT a.id, a.entitas_id, a.detail_json, ${batasi ? 'p.historis' : '1'} AS historis
    FROM audit_apotek a
    ${batasi ? 'JOIN putusan_sengketa_diterima p ON p.audit_id = a.id' : ''}
    WHERE a.aksi = ? AND a.entitas = ?
  ''', [aksiPutusSengketa, 'retur_penjualan']);
  final keputusan = <String, List<KeputusanSengketa>>{};
  for (final row in rows) {
    final returId = row['entitas_id'];
    final raw = row['detail_json'];
    if (returId is! String) continue;
    final riwayat = keputusan.putIfAbsent(returId, () => []);
    if (raw is! String) continue;
    try {
      final detail = jsonDecode(raw);
      if (detail case {
        'shift_pembayar_id': final String? shiftId,
        'shift_bukti_sinkron_id': final String? shiftBuktiSinkron,
        'menggantikan': final List sebelumnya,
      } when shiftId != null || detail['bukti_luar_shift'] == true) {
        riwayat.add((
          id: row['id'] as String,
          shiftId: shiftId,
          shiftBuktiSinkron: shiftBuktiSinkron,
          buktiLuarShift: detail['bukti_luar_shift'] == true,
          menggantikan: sebelumnya.whereType<String>().toSet(),
          historis: row['historis'] == 1,
        ));
      }
    } on FormatException {
      continue;
    }
  }
  return keputusan.map((returId, entries) {
    // APJ dapat mengganti alokasi historis di HP lain tanpa mengetahui ID lokalnya.
    final apjBaru = entries.where((item) => !item.historis).toList();
    final berlaku = apjBaru.isEmpty ? entries : apjBaru;
    final digantikan = berlaku.expand((item) => item.menggantikan).toSet();
    return MapEntry(
      returId,
      berlaku.where((item) => !digantikan.contains(item.id)).toList(),
    );
  });
}

Future<void> pasangOtorisasiSengketa(DatabaseExecutor db) async {
  await db.execute('''
    CREATE TABLE putusan_sengketa_diterima (
      audit_id TEXT PRIMARY KEY NOT NULL REFERENCES audit_apotek(id),
      historis INTEGER NOT NULL CHECK (historis IN (0, 1)),
      penerbit_lokal INTEGER NOT NULL DEFAULT 0 CHECK (penerbit_lokal IN (0, 1))
    )
  ''');
  final aktif = await bacaKeputusanSengketa(db, batasi: false);
  final batch = db.batch();
  for (final putusan in aktif.values.expand((list) => list)) {
    batch.insert('putusan_sengketa_diterima', {'audit_id': putusan.id, 'historis': 1});
  }
  await batch.commit(noResult: true);
}

bool auditPutusanSengketa(Map<String, Object?> audit) =>
    audit['aksi'] == aksiPutusSengketa && audit['entitas'] == 'retur_penjualan';

Future<void> terimaPutusanApj(
  DatabaseExecutor db, Map<String, Object?> audit, {
  bool penerbitLokal = false,
}) async {
  final id = audit['id'];
  final aktorId = audit['aktor_id'];
  if (id is! String || aktorId is! String || audit['aktor_peran'] != 'apj') return;
  final pengguna = await loadPenggunaInExecutor(db, aktorId);
  if (pengguna == null || !pengguna.isAktif || pengguna.peran != PeranPengguna.apj) return;
  await db.insert('putusan_sengketa_diterima', {
    'audit_id': id, 'historis': 0, 'penerbit_lokal': penerbitLokal ? 1 : 0,
  });
}

Future<Set<String>> putusanEfektifPenerbit(DatabaseExecutor db) async {
  final lokal = (await db.query(
    'putusan_sengketa_diterima', columns: ['audit_id'], where: 'penerbit_lokal = 1',
  )).map((row) => row['audit_id'] as String).toSet();
  if (lokal.isEmpty) return {};
  final aktif = await bacaKeputusanSengketa(db, batasi: true);
  return {
    for (final entries in aktif.values)
      if (entries.map((item) => item.shiftId).toSet().length == 1)
        for (final item in entries)
          if (lokal.contains(item.id)) item.id,
  };
}

String? sidikPutusanSnapshot(Map<String, Object?> audit, String deviceId) {
  if (!auditPutusanSengketa(audit) || audit['source_device_id'] != deviceId ||
      audit['aktor_peran'] != 'apj' || audit['aktor_id'] is! String ||
      audit['id'] is! String || audit['detail_json'] is! String ||
      audit['entitas_id'] is! String) {
    return null;
  }
  final isi = jsonEncode([
    deviceId, audit['id'], audit['aktor_id'], audit['aktor_peran'], audit['entitas_id'],
    audit['detail_json'],
  ]);
  return sha256.convert(utf8.encode(isi)).toString();
}

Future<void> terimaPutusanSnapshot(
  DatabaseExecutor db, {
  required Map<String, Object?> audit,
  required String eventId,
  required String pengirim,
  required Object? bukti,
}) async {
  final id = audit['id'];
  if (bukti is! String || eventId != 'init-$pengirim-audit-$id' ||
      bukti != sidikPutusanSnapshot(audit, pengirim)) {
    return;
  }
  final rows = await db.query('audit_apotek', where: 'id = ?', whereArgs: [id]);
  // Audit tersimpan mungkin berbeda dari salinan dengan ID yang sama.
  if (rows.isEmpty || sidikPutusanSnapshot(rows.single, pengirim) != bukti) return;
  await db.insert('putusan_sengketa_diterima', {'audit_id': id, 'historis': 0},
    conflictAlgorithm: ConflictAlgorithm.ignore,
  );
}
