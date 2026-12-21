import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/obat_repository.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/register_npp_repository.dart';
import 'package:apotek_app/data/repositories/resep_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/data/repositories/stok_repository.dart';
import 'package:apotek_app/data/repositories/transaksi_repository.dart';
import 'package:apotek_app/domain/enums/farmasi_enums.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/enums/kasir_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/obat.dart';
import 'package:apotek_app/domain/models/resep.dart';
import 'package:apotek_app/domain/models/transaksi.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/domain/utils/register_npp_csv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('Register NPP: snapshot immutable, saldo on-the-fly, CSV Pasal 86', () {
    late AppDatabase appDb;
    late DateTime now;
    late ObatRepository obatRepo;
    late StokRepository stokRepo;
    late PenggunaRepository penggunaRepo;
    late ResepRepository resepRepo;
    late ShiftRepository shiftRepo;
    late TransaksiRepository trxRepo;
    late RegisterNppRepository registerRepo;

    setUp(() async {
      now = DateTime(2026, 12, 5, 9, 0);
      appDb = await AppDatabase.openForTesting(
        factory: databaseFactoryFfiNoIsolate,
      );
      final pengaturanRepo = PengaturanRepository(appDb, clock: () => now);
      obatRepo = ObatRepository(appDb, clock: () => now);
      stokRepo = StokRepository(appDb, clock: () => now);
      penggunaRepo = PenggunaRepository(appDb, clock: () => now);
      resepRepo = ResepRepository(appDb, clock: () => now);
      shiftRepo = ShiftRepository(
        appDb,
        penggunaRepository: penggunaRepo,
        clock: () => now,
      );
      trxRepo = TransaksiRepository(
        appDb,
        pengaturanRepository: pengaturanRepo,
        clock: () => now,
      );
      registerRepo = RegisterNppRepository(appDb);
    });

    tearDown(() async {
      await appDb.close();
    });

    Future<ObatWithSatuan> buatObat({
      required String id,
      required String nama,
      required GolonganObat golongan,
      required JenisSp jenisSp,
      required String bentuk,
      required String kekuatan,
      required int qtyAwal,
      required String nomorBatch,
    }) async {
      final obat = Obat(
        id: id,
        kodeSku: 'SKU-$id',
        namaObat: nama,
        bentukSediaan: bentuk,
        kekuatan: kekuatan,
        golonganObat: golongan,
        jenisSp: jenisSp,
        wajibResep: golongan.defaultWajibResep,
        lemariKhususNpp: golongan.isNpp,
        satuanDasar: 'Tablet',
        hargaJualDasar: 5000,
        hargaBeliReferensi: 3000,
        createdAt: now.toIso8601String(),
        updatedAt: now.toIso8601String(),
      );
      final sat = SatuanObat(
        id: '$id-s1',
        obatId: id,
        namaSatuan: 'Tablet',
        faktorKeDasar: 1,
        isSatuanDasar: true,
        hargaJual: 5000,
        isSatuanJualDefault: true,
      );
      await obatRepo.saveObat(obat: obat, satuanList: <SatuanObat>[sat]);
      await stokRepo.catatStokMasuk(
        obatId: id,
        jenisMutasi: JenisMutasi.saldoAwal,
        nomorBatch: nomorBatch,
        tanggalEdInput: '12/2028',
        satuan: sat,
        qtyInput: qtyAwal,
        hargaBeliSatuanInput: 3000,
      );
      return (await obatRepo.getObatWithSatuan(id))!;
    }

    Future<int> hitungMutasi() async {
      final rows = await appDb.db.rawQuery(
        'SELECT COUNT(*) AS c FROM mutasi_stok',
      );
      return (rows.first['c'] as int?) ?? 0;
    }

    test('Register menurunkan baris dari snapshot v8, saldo awal/akhir dihitung '
        'dari buku mutasi, dan master berubah tidak mengubah baris lama',
        () async {
      final narkotika = await buatObat(
        id: 'o-nark',
        nama: 'Morfin Injeksi',
        golongan: GolonganObat.narkotika,
        jenisSp: JenisSp.narkotika,
        bentuk: 'Injeksi',
        kekuatan: '10 mg/mL',
        qtyAwal: 100,
        nomorBatch: 'B-NARK-01',
      );
      await buatObat(
        id: 'o-psiko',
        nama: 'Diazepam',
        golongan: GolonganObat.psikotropika,
        jenisSp: JenisSp.psikotropika,
        bentuk: 'Tablet',
        kekuatan: '5 mg',
        qtyAwal: 50,
        nomorBatch: 'B-PSI-01',
      );
      await buatObat(
        id: 'o-prek',
        nama: 'Pseudoefedrin',
        golongan: GolonganObat.keras,
        jenisSp: JenisSp.prekursor,
        bentuk: 'Tablet',
        kekuatan: '60 mg',
        qtyAwal: 30,
        nomorBatch: 'B-PRE-01',
      );

      // Penyerahan NPP melalui resep terskrin agar nomor resep & pasien
      // tersimpan pada snapshot.
      final apj = await penggunaRepo.buatPengguna(
        nama: 'Apt. Register NPP',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-REG-NPP',
        sipaKadaluarsa: '2028-12-31',
        pinIterationsOverride: PinHasher.minIterations,
      );
      final draft = await resepRepo.simpanDraftResep(
        tanggalResepInput: '2026-12-05',
        jenisResep: JenisResep.biasa,
        namaPasien: 'Siti Register',
        alamatPasien: 'Jl. Uji Register No. 5',
        namaDokter: 'dr. Register',
        sipDokter: 'SIP-REG-01',
        items: <ResepItemInput>[
          ResepItemInput(
            obatId: narkotika.obat.id,
            satuanId: narkotika.satuanList.first.id,
            qtyInput: 5,
            aturanPakai: 'Sekali sehari 1 ampul',
          ),
        ],
        aktorId: apj.id,
      );
      await resepRepo.konfirmasiRsp(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id, nomorPenanda: draft.resep.nomorResep,
        apotekerId: apj.id, pin: '123456',
      );
      await resepRepo.simpanSkriningResep(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id,
        administratif: StatusSkrining.sesuai,
        farmasetik: StatusSkrining.sesuai,
        klinis: StatusSkrining.sesuai,
        statusTujuan: StatusResep.terskrin,
        apotekerId: apj.id,
      );

      now = DateTime(2026, 12, 6, 10, 0);
      final shift = await shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 0);
      final trx = await trxRepo.simpanPenjualan(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        items: <CartItemRequest>[
          CartItemRequest(
            obat: narkotika.obat,
            satuan: narkotika.satuanList.first,
            qtyInput: 5,
          ),
        ],
        infoFarmasi: InfoFarmasiInput(verifikasiResepAsli: true, noResep: draft.resep.nomorResep, itemJumlahSesuaiResep: true),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 50000,
        shiftId: shift.id,
        petugasId: apj.id,
        resepId: draft.resep.id,
      );

      final mutasiSebelum = await hitungMutasi();

      // 1. Kategori narkotika: saldo awal 100, keluar 5, saldo akhir 95.
      final nark = await registerRepo.muatRegister(
        kategori: RegisterNppKategori.narkotika,
        dari: DateTime(2026, 12, 1),
        sampai: DateTime(2026, 12, 31),
      );
      expect(nark.rows, hasLength(2));
      expect(nark.saldoAwal, 0);
      expect(nark.saldoAkhir, 95);
      expect(nark.totalMasuk, 100);
      expect(nark.totalKeluar, 5);

      final sale = nark.rows.last;
      expect(sale.namaObat, 'Morfin Injeksi');
      expect(sale.bentukSediaan, 'Injeksi');
      expect(sale.kekuatan, '10 mg/mL');
      expect(sale.golonganLabel, GolonganObat.narkotika.shortLabel);
      expect(sale.nomorBatch, 'B-NARK-01');
      expect(sale.tanggalEd, '2028-12-31');
      expect(sale.masuk, isFalse);
      expect(sale.jumlahBertanda, -5);
      expect(sale.nomorDokumen, trx.transaksi.nomorNota);
      expect(sale.nomorResep, draft.resep.nomorResep);
      expect(sale.pasien, 'Siti Register');
      expect(sale.petugas, isNotEmpty);
      expect(sale.saldoSetelah, 95);

      // 2. Periode yang dimulai setelah saldo awal: saldoAwal diturunkan dari
      // seluruh mutasi sebelumnya.
      final periode = await registerRepo.muatRegister(
        kategori: RegisterNppKategori.narkotika,
        dari: DateTime(2026, 12, 6),
        sampai: DateTime(2026, 12, 31),
      );
      expect(periode.saldoAwal, 100);
      expect(periode.rows, hasLength(1));
      expect(periode.rows.single.saldoSetelah, 95);
      expect(periode.saldoAkhir, 95);

      // 3. Kategori lain berdiri sendiri dan `semua` adalah gabungannya.
      final psiko = await registerRepo.muatRegister(
        kategori: RegisterNppKategori.psikotropika,
        dari: DateTime(2026, 12, 1),
        sampai: DateTime(2026, 12, 31),
      );
      expect(psiko.rows, hasLength(1));
      expect(psiko.saldoAkhir, 50);
      expect(psiko.rows.single.golonganLabel, GolonganObat.psikotropika.shortLabel);

      final prekursor = await registerRepo.muatRegister(
        kategori: RegisterNppKategori.prekursor,
        dari: DateTime(2026, 12, 1),
        sampai: DateTime(2026, 12, 31),
      );
      expect(prekursor.rows, hasLength(1));
      expect(prekursor.saldoAkhir, 30);
      expect(prekursor.rows.single.golonganLabel, 'Prekursor');

      final semua = await registerRepo.muatRegister(
        kategori: RegisterNppKategori.semua,
        dari: DateTime(2026, 12, 1),
        sampai: DateTime(2026, 12, 31),
      );
      expect(semua.rows, hasLength(4));
      expect(semua.saldoAkhir, 175);

      // 4. Immutability: master obat berubah, baris register tetap memakai
      // snapshot saat transaksi.
      await appDb.db.update(
        'obat',
        <String, Object?>{
          'nama_obat': 'Morfin Nama Baru',
          'bentuk_sediaan': 'Tablet',
          'kekuatan': '99 mg',
        },
        where: 'id = ?',
        whereArgs: <Object?>[narkotika.obat.id],
      );
      final narkSetelahEdit = await registerRepo.muatRegister(
        kategori: RegisterNppKategori.narkotika,
        dari: DateTime(2026, 12, 1),
        sampai: DateTime(2026, 12, 31),
      );
      expect(narkSetelahEdit.rows.last.namaObat, 'Morfin Injeksi');
      expect(narkSetelahEdit.rows.last.bentukSediaan, 'Injeksi');
      expect(narkSetelahEdit.rows.last.kekuatan, '10 mg/mL');

      // 5. Register baca-saja: membaca register tidak menambah mutasi.
      expect(await hitungMutasi(), mutasiSebelum);
    });

    test('Saldo aktif dan karantina dipisah: contoh audit 10 keluar 2 + retur '
        'pelanggan 1 ke karantina menghasilkan aktif 8, karantina 1, total 9',
        () async {
      final obat = await buatObat(
        id: 'o-karantina',
        nama: 'Morfin Karantina',
        golongan: GolonganObat.narkotika,
        jenisSp: JenisSp.narkotika,
        bentuk: 'Tablet',
        kekuatan: '10 mg',
        qtyAwal: 10,
        nomorBatch: 'B-KAR-01',
      );
      final apj = await penggunaRepo.buatPengguna(
        nama: 'Apt. Karantina',
        peran: PeranPengguna.apj,
        pin: '123456',
        nomorSipa: 'SIPA-KAR-01',
        sipaKadaluarsa: '2028-12-31',
        pinIterationsOverride: PinHasher.minIterations,
      );
      final draft = await resepRepo.simpanDraftResep(
        tanggalResepInput: '2026-12-05',
        jenisResep: JenisResep.biasa,
        namaPasien: 'Pasien Karantina',
        alamatPasien: 'Jl. Uji Karantina No. 1',
        namaDokter: 'dr. Karantina',
        sipDokter: 'SIP-KAR-01',
        items: <ResepItemInput>[
          ResepItemInput(
            obatId: obat.obat.id,
            satuanId: obat.satuanList.first.id,
            qtyInput: 2,
            aturanPakai: 'Sekali sehari 1 tablet',
          ),
        ],
        aktorId: apj.id,
      );
      await resepRepo.konfirmasiRsp(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id, nomorPenanda: draft.resep.nomorResep,
        apotekerId: apj.id, pin: '123456',
      );
      await resepRepo.simpanSkriningResep(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        resepId: draft.resep.id,
        administratif: StatusSkrining.sesuai,
        farmasetik: StatusSkrining.sesuai,
        klinis: StatusSkrining.sesuai,
        statusTujuan: StatusResep.terskrin,
        apotekerId: apj.id,
      );

      now = DateTime(2026, 12, 6, 10, 0);
      final shift = await shiftRepo.bukaShift(penggunaId: apj.id, modalAwal: 0);
      final trx = await trxRepo.simpanPenjualan(
        versiDiperiksa: (await resepRepo.getResepDetail(draft.resep.id))!.versiDiperiksa,
        items: <CartItemRequest>[
          CartItemRequest(
            obat: obat.obat,
            satuan: obat.satuanList.first,
            qtyInput: 2,
          ),
        ],
        infoFarmasi: InfoFarmasiInput(verifikasiResepAsli: true, noResep: draft.resep.nomorResep, itemJumlahSesuaiResep: true),
        metodeBayar: MetodeBayar.tunai,
        nominalDiterima: 20000,
        shiftId: shift.id,
        petugasId: apj.id,
        resepId: draft.resep.id,
      );

      final item = trx.items.single;
      now = DateTime(2026, 12, 6, 11, 0);
      await trxRepo.catatReturPenjualan(
        transaksiId: trx.transaksi.id,
        items: <ReturItemRequest>[
          ReturItemRequest(
            transaksiItemId: item.item.id,
            batchId: item.batches.single.batchId,
            qtyDasar: 1,
          ),
        ],
        alasanRetur: 'Kemasan rusak',
        metodeRefund: MetodeBayar.tunai,
      );

      final result = await registerRepo.muatRegister(
        kategori: RegisterNppKategori.narkotika,
        dari: DateTime(2026, 12, 1),
        sampai: DateTime(2026, 12, 31),
      );

      // Mutasi: saldo awal +10, keluar 2 (aktif -2), retur karantina +1
      // (aktif 0, karantina +1).
      expect(result.rows, hasLength(3));
      expect(result.saldoAwal, 0);
      expect(result.saldoAkhirAktif, 8);
      expect(result.saldoAkhirKarantina, 1);
      expect(result.saldoAkhir, 9);

      final retur = result.rows.last;
      expect(retur.jenisMutasiLabel, 'Retur Pelanggan (Karantina)');
      expect(retur.efekAktif, 0);
      expect(retur.efekKarantina, 1);
      expect(retur.saldoAktifSetelah, 8);
      expect(retur.saldoKarantinaSetelah, 1);
      expect(retur.saldoSetelah, 9);
      expect(retur.nomorDokumen, isNotNull);
      expect(retur.nomorDokumen, isNotEmpty);

      // Pemindahan aktif -> karantina juga tercatat, bukan efek net 0.
      final batch = (await stokRepo.listBatchSummaries(obat.obat.id)).single;
      now = DateTime(2026, 12, 6, 12, 0);
      await stokRepo.catatMutasiBatchSpesifik(
        obatId: obat.obat.id,
        batchId: batch.batch.id,
        jenisMutasi: JenisMutasi.karantinaMasuk,
        satuan: obat.satuanList.first,
        qtyInput: 1,
        catatan: 'Kemasan penyok',
        noDokumenRef: 'BAP-KAR-01',
      );
      final setelahPindah = await registerRepo.muatRegister(
        kategori: RegisterNppKategori.narkotika,
        dari: DateTime(2026, 12, 1),
        sampai: DateTime(2026, 12, 31),
      );
      final pindah = setelahPindah.rows.last;
      expect(pindah.isPindahLokasiStok, isTrue);
      expect(pindah.labelJumlah, 'Ke Karantina 1');
      expect(pindah.efekAktif, -1);
      expect(pindah.efekKarantina, 1);
      expect(pindah.nomorDokumen, 'BAP-KAR-01');
      expect(setelahPindah.saldoAkhirAktif, 7);
      expect(setelahPindah.saldoAkhirKarantina, 2);
      expect(setelahPindah.saldoAkhir, 9);
    });

    test('Periode terbalik ditolak tanpa menyentuh basis data', () async {
      await expectLater(
        registerRepo.muatRegister(
          kategori: RegisterNppKategori.semua,
          dari: DateTime(2026, 12, 31),
          sampai: DateTime(2026, 12, 1),
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });
  });

  group('CSV Register NPP sesuai Pasal 86 ayat (2)', () {
    RegisterNppRow row() {
      return const RegisterNppRow(
        id: 'm-1',
        waktuMutasi: '2026-12-06 10:00:00',
        jenisMutasiLabel: 'Penjualan Dispensing',
        namaObat: 'Obat, "Khusus"',
        bentukSediaan: 'Tablet',
        kekuatan: '5 mg',
        golonganLabel: 'Narkotika',
        nomorBatch: 'B-1',
        tanggalEd: '2028-12-31',
        qtyMasuk: 0,
        qtyKeluar: 2,
        efekStok: -2,
        efekAktif: -2,
        efekKarantina: 0,
        masuk: false,
        nomorDokumen: 'TRX-A-20261206-0001',
        tujuanPenyerahan: 'Budi',
        nomorResep: 'RSP-1',
        pasien: 'Budi',
        petugas: 'Apt. A',
        catatan: null,
        saldoSetelah: 8,
        saldoAktifSetelah: 8,
        saldoKarantinaSetelah: 0,
      );
    }

    RegisterNppResult result() {
      return RegisterNppResult(
        rows: <RegisterNppRow>[row()],
        saldoAwal: 10,
        saldoAkhir: 8,
        saldoAwalAktif: 10,
        saldoAwalKarantina: 0,
        saldoAkhirAktif: 8,
        saldoAkhirKarantina: 0,
        dari: '2026-12-01',
        sampai: '2026-12-31',
        kategori: RegisterNppKategori.semua,
      );
    }

    test('Header memuat seluruh unsur register dan BOM UTF-8 opsional', () {
      final csv = buildRegisterNppCsv(result());
      expect(csv.startsWith('\uFEFF'), isTrue);
      final lines = csv.substring(1).split('\n');
      expect(
        lines.first,
        'No,Tanggal,Jenis Mutasi,Nama Obat,Bentuk Sediaan,Kekuatan,Golongan,'
        'Nomor Batch,Tanggal ED,Arah Mutasi,Jumlah Aktif,Jumlah Karantina,'
        'Nomor Dokumen,Nomor Resep,Tujuan Penyerahan,Identitas Pasien,'
        'Petugas,Saldo Aktif,Saldo Karantina,Saldo Total',
      );
      expect(buildRegisterNppCsv(result(), withBom: false).startsWith('\uFEFF'),
          isFalse);
    });

    test('Baris mengikuti RFC 4180, arah mutasi, dan saldo berjalan', () {
      final csv = buildRegisterNppCsv(result(), withBom: false);
      expect(
        csv,
        contains(
          '1,2026-12-06,Penjualan Dispensing,"Obat, ""Khusus""",Tablet,5 mg,'
          'Narkotika,B-1,2028-12-31,Keluar,-2,0,TRX-A-20261206-0001,RSP-1,'
          'Budi,Budi,Apt. A,8,0,8',
        ),
      );
    });

    test('Mutasi pemindahan ke karantina tampil dengan qty tiap lokasi, '
        'bukan efek net 0', () {
      const transfer = RegisterNppRow(
        id: 'm-2',
        waktuMutasi: '2026-12-07 10:00:00',
        jenisMutasiLabel: 'Pindah ke Karantina',
        namaObat: 'Obat, "Khusus"',
        bentukSediaan: 'Tablet',
        kekuatan: '5 mg',
        golonganLabel: 'Narkotika',
        nomorBatch: 'B-1',
        tanggalEd: '2028-12-31',
        qtyMasuk: 0,
        qtyKeluar: 1,
        efekStok: 0,
        efekAktif: -1,
        efekKarantina: 1,
        masuk: false,
        nomorDokumen: 'OPN-20261207-001',
        tujuanPenyerahan: null,
        nomorResep: null,
        pasien: null,
        petugas: 'Apt. A',
        catatan: 'Kemasan rusak',
        saldoSetelah: 8,
        saldoAktifSetelah: 7,
        saldoKarantinaSetelah: 1,
      );
      final csv = buildRegisterNppCsv(
        const RegisterNppResult(
          rows: <RegisterNppRow>[transfer],
          saldoAwal: 8,
          saldoAkhir: 8,
          saldoAwalAktif: 8,
          saldoAwalKarantina: 0,
          saldoAkhirAktif: 7,
          saldoAkhirKarantina: 1,
          dari: '2026-12-01',
          sampai: '2026-12-31',
          kategori: RegisterNppKategori.semua,
        ),
        withBom: false,
      );
      expect(
        csv,
        contains(
          '1,2026-12-07,Pindah ke Karantina,"Obat, ""Khusus""",Tablet,5 mg,'
          'Narkotika,B-1,2028-12-31,Pindah Lokasi,-1,1,OPN-20261207-001,,,,'
          'Apt. A,7,1,8',
        ),
      );
      expect(transfer.isPindahLokasiStok, isTrue);
      expect(transfer.labelJumlah, 'Ke Karantina 1');
    });
  });
}
