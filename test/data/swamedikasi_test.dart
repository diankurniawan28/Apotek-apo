import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/buku_kas_repository.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/swamedikasi_repository.dart';
import 'package:apotek_app/data/repositories/sync_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/swamedikasi.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/buku_kas_csv.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/domain/utils/receipt_formatter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final sekarang = DateTime(2026, 12, 16, 12);
  const pin = '123456';
  const keluhan = 'KELUHAN SINTETIS SWA';
  const edukasi = 'EDUKASI SINTETIS SWA';
  const catatan = CatatanSwamedikasi(keluhan: keluhan, durasi: 'Durasi uji', informasi: 'ALERGI SINTETIS SWA');
  late Directory dir;
  late AppDatabase db;
  late PenggunaRepository pengguna;
  late ObatRepository obat;
  late StokRepository stok;
  late ShiftRepository shift;
  late TransaksiRepository transaksi;
  late SwamedikasiRepository swamedikasi;
  final ids = <PeranPengguna, String>{};

  Future<void> bukaDb({int version = AppDatabase.schemaVersion}) async {
    db = await AppDatabase.openAtPath('${dir.path}/apotek.db', factory: databaseFactoryFfiNoIsolate, version: version);
    pengguna = PenggunaRepository(db, clock: () => sekarang);
    obat = ObatRepository(db, clock: () => sekarang);
    stok = StokRepository(db, clock: () => sekarang);
    shift = ShiftRepository(db, clock: () => sekarang);
    transaksi = TransaksiRepository(db, clock: () => sekarang);
    swamedikasi = transaksi.swamedikasi;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('apotek-swa-');
    await bukaDb(version: 27);
    for (final peran in PeranPengguna.values) {
      final akun = await pengguna.buatPengguna(
        nama: 'Uji ${peran.label}', peran: peran, pin: pin,
        nomorSipa: peran.isApoteker ? 'SIPA Uji ${peran.name}' : null,
        sipaKadaluarsa: peran.isApoteker ? '2028-12-31' : null,
        pinIterationsOverride: PinHasher.minIterations,
      );
      ids[peran] = akun.id;
    }
    await db.close();
    await bukaDb(version: 28);
    expect(await db.db.query('putusan_sengketa_diterima'), isEmpty);
    await db.close();
    await bukaDb();
    await shift.bukaShift(penggunaId: ids[PeranPengguna.kasir]!, modalAwal: 0);
  });

  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<AksesLaporan> akses(PeranPengguna peran) =>
      pengguna.verifikasiAksesLaporan(penggunaId: ids[peran]!, pin: pin);

  Future<LayananSwamedikasi> draf(String id, {bool rujuk = false}) async {
    final kasir = await akses(PeranPengguna.kasir);
    final penulis = await akses(rujuk ? PeranPengguna.apj : PeranPengguna.ttk);
    await swamedikasi.bukaPermintaan(kasir, id);
    await swamedikasi.bukaPermintaan(kasir, id);
    final awal = await swamedikasi.ambilUntukDitinjau(penulis, id);
    await swamedikasi.simpanDraf(penulis, awal, catatan, kondisiRujukan: rujuk ? 'KONDISI SINTETIS SWA' : null);
    return swamedikasi.ambilUntukDitinjau(penulis, id);
  }

  Future<CartItemRequest> siapkanObat(String id, GolonganObat golongan, {int jumlah = 1}) async {
    final master = Obat(
      id: id, kodeSku: 'SKU-$id', namaObat: 'Obat Uji $id', golonganObat: golongan,
      jenisSp: JenisSp.reguler, wajibResep: golongan.defaultWajibResep,
      lemariKhususNpp: false, satuanDasar: 'Unit', hargaJualDasar: 5000,
      createdAt: sekarang.toIso8601String(), updatedAt: sekarang.toIso8601String(),
    );
    final satuan = SatuanObat(id: '$id-unit', obatId: id, namaSatuan: 'Unit',
      faktorKeDasar: 1, isSatuanDasar: true, isSatuanJualDefault: true, hargaJual: 5000,
    );
    await obat.saveObat(obat: master, satuanList: [satuan]);
    if (!golongan.defaultWajibResep) {
      for (final (nama, ed) in [('Akhir', '12/2028'), ('Awal', '12/2027')]) {
        await stok.catatStokMasuk(
          obatId: id, jenisMutasi: JenisMutasi.saldoAwal, nomorBatch: '$id-$nama',
          tanggalEdInput: ed, satuan: satuan, qtyInput: 2, hargaBeliSatuanInput: 2000,
        );
      }
    }
    return CartItemRequest(obat: master, satuan: satuan, qtyInput: jumlah);
  }

  PenyerahanSwamedikasi perintah(AksesLaporan akses, LayananSwamedikasi layanan) =>
      PenyerahanSwamedikasi(akses: akses, id: layanan.id, revisi: layanan.revisi, edukasi: edukasi);

  test('Kode permintaan unik, dan percobaan ulang ID mengembalikan kode yang sama', () async {
    final kasir = await akses(PeranPengguna.kasir);
    const id = 'a4a74c59-68e9-4544-a755-71429144427f';
    const bentrok = 'a4a74c59-6991-42b9-9d69-be22cb63c9b8';
    const lain = 'a4a74c5a-6991-42b9-9d69-be22cb63c9b8';
    expect(await swamedikasi.bukaPermintaan(kasir, id), 'a4a74c59');
    expect(await swamedikasi.bukaPermintaan(kasir, id), 'a4a74c59');
    await expectLater(
      swamedikasi.bukaPermintaan(kasir, bentrok),
      throwsA(isA<KodePermintaanSwamedikasiBentrok>()),
    );
    expect(await swamedikasi.bukaPermintaan(kasir, lain), 'a4a74c5a');
    final daftar = await swamedikasi.daftar(await akses(PeranPengguna.ttk));
    expect(daftar.map((layanan) => layanan.id), unorderedEquals([id, lain]));
  });

  test('Dua draf v29 dengan awalan sama tetap berbeda dan menyimpan catatan asli', () async {
    const idA = 'a4a74c59-68e9-4544-a755-71429144427f';
    const idB = 'a4a74c59-6991-42b9-9d69-be22cb63c9b8';
    final waktu = sekarang.toUtc().toIso8601String();
    for (final (id, keluhan) in [(idA, 'Catatan sintetis A'), (idB, 'Catatan sintetis B')]) {
      await db.db.insert('swamedikasi_lokal', {
        'id': id,
        'status': StatusSwamedikasi.draf.name,
        'waktu_buka': waktu,
        'waktu_ubah': waktu,
        'pembuka_id': ids[PeranPengguna.kasir],
        'keluhan': keluhan,
      });
    }
    await db.close();
    await bukaDb();

    final ttk = await akses(PeranPengguna.ttk);
    final kasir = await akses(PeranPengguna.kasir);
    final barisTunggal = (await swamedikasi.daftar(ttk, batas: 1)).single;
    expect(barisTunggal.id, idA);
    expect(barisTunggal.kodeTampil, idA);
    final antrean = await swamedikasi.daftar(ttk);
    expect(antrean.map((layanan) => (layanan.id, layanan.kodeTampil, layanan.catatan.keluhan)),
        [(idA, idA, 'Catatan sintetis A'), (idB, idB, 'Catatan sintetis B')]);
    expect(await swamedikasi.bukaPermintaan(kasir, idB), idB);
    expect((await db.db.query('swamedikasi_lokal')).map((row) => row['id']),
        unorderedEquals([idA, idB]));
    await expectLater(swamedikasi.daftar(kasir), throwsA(isA<AuthorizationException>()));
  });

  test('Dua golongan layak, FEFO, buka ulang dan retry konkuren mempertahankan satu nota', () async {
    expect(await db.db.getVersion(), 30);
    final bebas = await siapkanObat('bebas', GolonganObat.bebas, jumlah: 3);
    final obt = await siapkanObat('obt', GolonganObat.bebasTerbatas);
    final layanan = await draf('layanan-1');
    await db.close();
    await bukaDb();
    final apoteker = await akses(PeranPengguna.apotekerPendamping);
    final cari = await swamedikasi.cariObat(apoteker, 'Obat Uji');
    expect(cari.map((o) => o.id), unorderedEquals(['bebas', 'obt']));
    expect((await swamedikasi.ambilUntukDitinjau(apoteker, layanan.id)).catatan.keluhan, keluhan);
    Future<TransaksiDetail> serahkan(AksesLaporan aktor) => transaksi.simpanPenyerahanSwamedikasi(
      penyerahan: perintah(aktor, layanan), items: [bebas, obt],
      metodeBayar: MetodeBayar.tunai, totalDisetujui: 20000, nominalDiterima: 20000,
    );
    final duaPercobaan = await Future.wait([serahkan(apoteker), serahkan(apoteker)]);
    final notaId = duaPercobaan.first.transaksi.id;
    expect(duaPercobaan.map((d) => d.transaksi.id).toSet(), {notaId});
    await db.close();
    await bukaDb();
    final apotekerUlang = await akses(PeranPengguna.apotekerPendamping);
    final nota = await serahkan(apotekerUlang);
    expect(nota.transaksi.id, notaId);
    expect(nota.transaksi.totalBayar, 20000);
    expect(nota.items.first.batches.map((b) => (b.nomorBatchSnapshot, b.tanggalEdSnapshot, b.qtyDasar)), [
      ('bebas-Awal', '2027-12-31', 2), ('bebas-Akhir', '2028-12-31', 1),
    ]);
    for (final baris in nota.items) {
      for (final batch in baris.batches) {
        final mutasi = (await db.db.query('mutasi_stok', where: 'id = ?', whereArgs: [batch.mutasiStokId])).single;
        expect(mutasi['batch_id'], batch.batchId);
        expect(mutasi['qty_keluar'], batch.qtyDasar);
        expect(mutasi['jenis_mutasi'], JenisMutasi.penjualanDispensing.dbValue);
      }
    }
    expect(await db.db.query('transaksi'), hasLength(1));
    expect(await db.db.query('swamedikasi_lokal'), hasLength(1));
    final hasil = await swamedikasi.ambilUntukDitinjau(apotekerUlang, layanan.id);
    expect(hasil.status, StatusSwamedikasi.diserahkan);
    expect(hasil.transaksiId, notaId);
    expect(hasil.pembukaId, ids[PeranPengguna.kasir]);
    expect(hasil.petugasDrafId, ids[PeranPengguna.ttk]);
    expect(hasil.apotekerId, ids[PeranPengguna.apotekerPendamping]);
    expect(hasil.waktuPutusan, sekarang.toUtc().toIso8601String());

    final cfg = await PengaturanRepository(db).getPengaturan();
    final struk = formatReceiptText(detail: nota, pengaturan: cfg);
    final bukuKas = await BukuKasRepository(db).bukuKas(
      akunKasId: 'akunkas-kas-kecil', tanggalAwal: '2026-12-16', tanggalAkhir: '2026-12-16',
      aktorId: ids[PeranPengguna.apj],
    );
    expect(struk, contains(nota.transaksi.nomorNota));
    expect(bukuKas.baris.any((b) => b.debit == 20000), isTrue);
    await SyncRepository(db, clock: () => sekarang).enqueueInitialSnapshot();
    final outbox = (await db.db.query('sync_outbox')).toString();
    expect(outbox, contains('transaksi_created'));
    expect(outbox, contains('init-'));
    for (final data in [struk, buildBukuKasCsv(bukuKas), outbox]) {
      expect(data, isNot(contains('SINTETIS SWA')));
      expect(data, isNot(contains(layanan.id)));
    }

    final penggunaKasir = await akses(PeranPengguna.kasir);
    await expectLater(swamedikasi.daftar(penggunaKasir), throwsA(isA<AuthorizationException>()));
    final ttk = await akses(PeranPengguna.ttk);
    await expectLater(swamedikasi.ambilUntukDitinjau(ttk, layanan.id), throwsA(isA<AuthorizationException>()));
    final shiftAktif = (await shift.getShiftAktif())!;
    final notaBiasa = await transaksi.simpanPenjualan(
      items: [obt], infoFarmasi: const InfoFarmasiInput(), metodeBayar: MetodeBayar.tunai,
      nominalDiterima: 5000, shiftId: shiftAktif.id, petugasId: ids[PeranPengguna.kasir],
    );
    expect(notaBiasa.transaksi.id, isNot(notaId));
    expect(await db.db.query('swamedikasi_lokal'), hasLength(1));
  });

  test('Jalur simpan dan serah menolak akun, golongan, serta stok yang tidak memenuhi syarat', () async {
    final bebas = await siapkanObat('bebas', GolonganObat.bebas);
    final keras = await siapkanObat('keras', GolonganObat.keras);
    final takJelas = await siapkanObat('tak-jelas', GolonganObat.lainnya);
    await db.db.execute('PRAGMA ignore_check_constraints = ON');
    try {
      await db.db.update('obat', {'golongan_obat': ''}, where: 'id = ?', whereArgs: ['tak-jelas']);
    } finally {
      await db.db.execute('PRAGMA ignore_check_constraints = OFF');
    }
    final layanan = await draf('layanan-tolak');
    final apj = await akses(PeranPengguna.apj);
    expect((await swamedikasi.cariObat(apj, '')).map((o) => o.id), ['bebas']);
    for (final peran in [PeranPengguna.kasir, PeranPengguna.ttk]) {
      final aktor = await akses(peran);
      await expectLater(swamedikasi.tutupTanpaPenjualan(
        akses: aktor, layanan: layanan, hasil: StatusSwamedikasi.tidakDiserahkan, alasan: 'Alasan uji', edukasi: edukasi,
      ), throwsA(isA<AuthorizationException>()));
      await expectLater(transaksi.simpanPenyerahanSwamedikasi(
        penyerahan: perintah(aktor, layanan), items: [bebas],
        metodeBayar: MetodeBayar.tunai, totalDisetujui: 5000, nominalDiterima: 5000,
      ), throwsA(isA<AuthorizationException>()));
    }
    final kasir = await akses(PeranPengguna.kasir);
    await expectLater(swamedikasi.simpanDraf(kasir, layanan, catatan), throwsA(isA<AuthorizationException>()));
    for (final item in [keras, takJelas, CartItemRequest(obat: bebas.obat, satuan: bebas.satuan, qtyInput: 10)]) {
      await expectLater(transaksi.simpanPenyerahanSwamedikasi(
        penyerahan: perintah(apj, layanan), items: [item],
        metodeBayar: MetodeBayar.tunai, totalDisetujui: item.qtyInput * item.satuan.hargaJual, nominalDiterima: 50000,
      ), throwsA(anyOf(isA<DomainValidationException>(), isA<InsufficientStockException>())));
    }
    await db.db.execute('''
      CREATE TRIGGER uji_gagal_tutup BEFORE UPDATE ON swamedikasi_lokal
      WHEN NEW.status = 'diserahkan'
      BEGIN SELECT RAISE(ABORT, 'Uji rollback penyerahan'); END
    ''');
    final antreanSebelum = await db.db.query('sync_outbox', columns: ['id']);
    await expectLater(transaksi.simpanPenyerahanSwamedikasi(
      penyerahan: perintah(apj, layanan), items: [bebas],
      metodeBayar: MetodeBayar.tunai, totalDisetujui: 5000, nominalDiterima: 5000,
    ), throwsA(isA<DatabaseException>()));
    expect(await db.db.query('sync_outbox', columns: ['id']), antreanSebelum);
    expect(await db.db.query('transaksi'), isEmpty);
    expect(await db.db.query('mutasi_stok', columns: ['id']), hasLength(4));
    expect((await swamedikasi.ambilUntukDitinjau(apj, layanan.id)).status, StatusSwamedikasi.draf);
  });

  test('Total dan kembalian tunai mengikuti pembulatan, perubahan harga meminta konfirmasi ulang', () async {
    final obatTunai = await siapkanObat('tunai', GolonganObat.bebas);
    final obatNontunai = await siapkanObat('nontunai', GolonganObat.bebasTerbatas);
    final apj = await akses(PeranPengguna.apj);
    final cfg = PengaturanRepository(db);
    await cfg.savePengaturan((await cfg.getPengaturan()).copyWith(pembulatanTunaiKelipatan: 500));
    final tunai = await draf('pembulatan-uji');
    await db.db.update('satuan_obat', {'harga_jual': 5250}, where: 'id = ?', whereArgs: [obatTunai.satuan.id]);
    final quote = await transaksi.tinjauPembayaranSwamedikasi([obatTunai], MetodeBayar.tunai);
    expect((quote.ringkasan.subtotal, quote.ringkasan.pembulatanNominal, quote.ringkasan.totalBayar), (5250, 250, 5500));
    Future<TransaksiDetail> bayarTunai(int nominal) => transaksi.simpanPenyerahanSwamedikasi(
      penyerahan: perintah(apj, tunai), items: quote.items, metodeBayar: MetodeBayar.tunai,
      totalDisetujui: quote.ringkasan.totalBayar, nominalDiterima: nominal,
    );
    await expectLater(bayarTunai(5250), throwsA(isA<DomainValidationException>()));
    expect(await db.db.query('transaksi'), isEmpty);
    final notaTunai = await bayarTunai(6000);
    expect((notaTunai.transaksi.totalBayar, notaTunai.transaksi.nominalDiterima, notaTunai.transaksi.kembalian), (5500, 6000, 500));

    final nontunai = await draf('perubahan-harga-uji');
    for (final (metode, hargaAwal, hargaBaru) in [
      (MetodeBayar.qris, 5000, 5500), (MetodeBayar.transfer, 5500, 4500),
    ]) {
      final awal = await transaksi.tinjauPembayaranSwamedikasi([obatNontunai], metode);
      expect(awal.ringkasan.totalBayar, hargaAwal);
      await db.db.update('satuan_obat', {'harga_jual': hargaBaru}, where: 'id = ?', whereArgs: [obatNontunai.satuan.id]);
      await expectLater(transaksi.simpanPenyerahanSwamedikasi(
        penyerahan: perintah(apj, nontunai), items: awal.items, metodeBayar: metode,
        totalDisetujui: hargaAwal, nominalDiterima: hargaAwal,
      ), throwsA(isA<TagihanSwamedikasiBerubah>()));
      expect(await db.db.query('transaksi'), hasLength(1));
    }
    final terbaru = await transaksi.tinjauPembayaranSwamedikasi([obatNontunai], MetodeBayar.transfer);
    final notaTransfer = await transaksi.simpanPenyerahanSwamedikasi(
      penyerahan: perintah(apj, nontunai), items: terbaru.items, metodeBayar: MetodeBayar.transfer,
      totalDisetujui: terbaru.ringkasan.totalBayar, nominalDiterima: terbaru.ringkasan.totalBayar,
    );
    expect((notaTransfer.transaksi.totalBayar, notaTransfer.transaksi.nominalDiterima, notaTransfer.transaksi.kembalian),
        (4500, 4500, 0));
  });

  test('Rujukan hanya bisa ditutup sebagai Dirujuk, kedua putusan tanpa obat tidak memutasi stok', () async {
    final bebas = await siapkanObat('bebas', GolonganObat.bebas);
    final apj = await akses(PeranPengguna.apj);
    final rujuk = await draf('rujuk', rujuk: true);
    await expectLater(transaksi.simpanPenyerahanSwamedikasi(
      penyerahan: perintah(apj, rujuk), items: [bebas], metodeBayar: MetodeBayar.tunai, totalDisetujui: 5000, nominalDiterima: 5000,
    ), throwsA(isA<DomainValidationException>()));
    Future<void> tutup(LayananSwamedikasi layanan, StatusSwamedikasi hasil) => swamedikasi.tutupTanpaPenjualan(
      akses: apj, layanan: layanan, hasil: hasil, alasan: 'ALASAN SINTETIS SWA', edukasi: edukasi,
    );
    await expectLater(tutup(rujuk, StatusSwamedikasi.tidakDiserahkan), throwsA(isA<DomainValidationException>()));
    await tutup(rujuk, StatusSwamedikasi.dirujuk);
    await tutup(rujuk, StatusSwamedikasi.dirujuk);
    final tidak = await draf('tidak-serah');
    await tutup(tidak, StatusSwamedikasi.tidakDiserahkan);
    final semua = await swamedikasi.daftar(apj);
    expect(semua.map((l) => l.status), unorderedEquals([StatusSwamedikasi.dirujuk, StatusSwamedikasi.tidakDiserahkan]));
    expect(semua.every((l) => l.transaksiId == null && l.edukasi == edukasi), isTrue);
    expect(await db.db.query('transaksi'), isEmpty);
    expect(await db.db.query('mutasi_stok'), hasLength(2));
  });
}
