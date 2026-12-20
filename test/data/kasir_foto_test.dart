import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/utils/kasir_foto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('Foto Kasir mencocokkan isi satuan, menolak konflik meski NIE sama', () async {
    final db = await AppDatabase.openForTesting(factory: databaseFactoryFfiNoIsolate);
    addTearDown(db.close);
    final repo = ObatRepository(db);
    const date = '2026-12-01T00:00:00Z';
    await repo.saveObat(
      obat: const Obat(
        id: 'k', kodeSku: 'K-1', namaObat: 'K2 Bone',
        nieBpom: 'CONTOH', pabrikPrinsipal: 'Uji', zatAktif: 'K2',
        golonganObat: GolonganObat.bebas, jenisSp: JenisSp.reguler,
        wajibResep: false, lemariKhususNpp: false, satuanDasar: 'Tablet',
        hargaJualDasar: 500, createdAt: date, updatedAt: date,
      ),
      satuanList: const [
        SatuanObat(id: 't', obatId: 'k', namaSatuan: 'Tablet', faktorKeDasar: 1,
            hargaJual: 500, isSatuanDasar: true, isSatuanJualDefault: true),
        SatuanObat(id: 'b', obatId: 'k', namaSatuan: 'Blister', faktorKeDasar: 10,
            hargaJual: 4500),
        SatuanObat(id: 'd', obatId: 'k', namaSatuan: 'Dus', faktorKeDasar: 100,
            hargaJual: 40000),
      ],
    );
    final items = (await repo.listObatSummaries()).items;
    const label = {'namaObat': 'k2 - bone', 'nieBpom': 'contoh'};
    final dus = cocokkanFoto({...label, 'kemasan': 'Dus 100 Tablet'}, items).single;
    expect(dus.satuan.id, 'd');
    expect(dus.satuan.hargaJual, 40000);
    expect(cocokkanFoto({...label, 'kemasan': 'Blister 10'}, items).single.satuan.id, 'b');
    for (final beda in [
      {'kemasan': 'Dus 10'}, {'kemasan': 'Blister 100'},
      {'pabrikPrinsipal': 'Lain'}, {'zatAktif': 'K3'},
      {'namaObat': 'K2 Bone Plus'}, {'kekuatan': '1 mg'},
    ]) {
      expect(cocokkanFoto({...label, ...beda}, items), isEmpty, reason: '$beda');
    }
    expect(await db.db.query('mutasi_stok'), isEmpty);
  });
}
