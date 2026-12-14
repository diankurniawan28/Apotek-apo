import 'dart:io';

import 'package:apotek_app/data/db/app_database.dart';
import 'package:apotek_app/data/repositories/pengaturan_repository.dart';
import 'package:apotek_app/data/repositories/pengguna_repository.dart';
import 'package:apotek_app/data/repositories/shift_repository.dart';
import 'package:apotek_app/domain/enums/fase4_enums.dart';
import 'package:apotek_app/domain/models/domain_exceptions.dart';
import 'package:apotek_app/domain/models/pengguna.dart';
import 'package:apotek_app/domain/utils/etiket_and_docs_pdf_layout.dart';
import 'package:apotek_app/domain/utils/pin_hasher.dart';
import 'package:apotek_app/domain/utils/rbac_evaluator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDatabase appDb;
  late PenggunaRepository penggunaRepo;
  late ShiftRepository shiftRepo;
  var clockNow = DateTime(2026, 12, 6, 8, 0);

  const pin = '123456';

  setUp(() async {
    clockNow = DateTime(2026, 12, 6, 8, 0);
    appDb = await AppDatabase.openForTesting(
      factory: databaseFactoryFfiNoIsolate,
    );
    penggunaRepo = PenggunaRepository(appDb, clock: () => clockNow);
    shiftRepo = ShiftRepository(
      appDb,
      penggunaRepository: penggunaRepo,
      clock: () => clockNow,
    );
  });

  tearDown(() async {
    await appDb.close();
  });

  Future<Pengguna> buatPengguna(
    String nama,
    PeranPengguna peran, {
    String? nomorSipa,
    bool delegasiTerimaNpp = false,
    String? aktorId,
  }) {
    return penggunaRepo.buatPengguna(
      nama: nama,
      peran: peran,
      pin: pin,
      nomorSipa: nomorSipa,
      sipaKadaluarsa: nomorSipa == null ? null : '2028-12-31',
      delegasiTerimaNpp: delegasiTerimaNpp,
      aktorId: aktorId,
      pinIterationsOverride: PinHasher.minIterations,
    );
  }

  Pengguna dummy({
    required String id,
    required PeranPengguna peran,
    String? sipa,
    bool delegasi = false,
    bool aktif = true,
  }) {
    return Pengguna(
      id: id,
      nama: id,
      peran: peran,
      pinHash: 'x',
      pinSalt: 'y',
      nomorSipa: sipa,
      sipaKadaluarsa: sipa == null ? null : '2028-12-31',
      delegasiTerimaNpp: delegasi,
      isAktif: aktif,
      createdAt: '2026-12-06T00:00:00Z',
      updatedAt: '2026-12-06T00:00:00Z',
    );
  }

  group('Matriks RBAC 4 peran x 8 aksi', () {
    final now = DateTime(2026, 12, 6, 10, 0);
    final apj = dummy(id: 'apj', peran: PeranPengguna.apj, sipa: 'SIPA-1');
    final apoteker = dummy(
      id: 'apt',
      peran: PeranPengguna.apotekerPendamping,
      sipa: 'SIPA-2',
    );
    final apotekerDelegasi = dummy(
      id: 'apt-del',
      peran: PeranPengguna.apotekerPendamping,
      sipa: 'SIPA-3',
      delegasi: true,
    );
    final apotekerTanpaSipa = dummy(
      id: 'apt-nosipa',
      peran: PeranPengguna.apotekerPendamping,
    );
    final ttk = dummy(id: 'ttk', peran: PeranPengguna.ttk);
    final kasir = dummy(id: 'kasir', peran: PeranPengguna.kasir);
    final kasirNonaktif =
        dummy(id: 'kasir-off', peran: PeranPengguna.kasir, aktif: false);

    bool allowed(Pengguna aktor, AksiRbac aksi, {String? target}) {
      return RbacEvaluator.check(
        aktor: aktor,
        aksi: aksi,
        now: now,
        targetShiftOwnerId: target,
      ).allowed;
    }

    test('APJ berwenang pada seluruh aksi', () {
      for (final aksi in AksiRbac.values) {
        expect(allowed(apj, aksi), isTrue, reason: aksi.label);
      }
    });

    test('Apoteker pendamping bergantung SIPA dan delegasi NPP', () {
      expect(allowed(apoteker, AksiRbac.skriningDanSerahObatKeras), isTrue);
      expect(allowed(apoteker, AksiRbac.siapkanEtiketStokEntri), isTrue);
      expect(allowed(apoteker, AksiRbac.jualObtBebasDanBayar), isTrue);
      expect(allowed(apoteker, AksiRbac.bukaTutupShift), isTrue);
      expect(allowed(apoteker, AksiRbac.buatPiutang), isTrue);
      expect(allowed(apoteker, AksiRbac.registerNpp), isTrue);

      expect(allowed(apoteker, AksiRbac.tandaTanganSp), isFalse);
      expect(allowed(apoteker, AksiRbac.salinanResepDanIter), isFalse);
      expect(
        allowed(apoteker, AksiRbac.finalisasiSelisihAtauVoidTerkendali),
        isFalse,
      );
      expect(allowed(apoteker, AksiRbac.terimaNpp), isFalse);

      expect(allowed(apotekerDelegasi, AksiRbac.terimaNpp), isTrue);
      expect(allowed(apotekerTanpaSipa, AksiRbac.terimaNpp), isFalse);
      expect(
        allowed(apotekerTanpaSipa, AksiRbac.skriningDanSerahObatKeras),
        isFalse,
      );
    });

    test('TTK hanya menyiapkan dan melayani penjualan bebas', () {
      expect(allowed(ttk, AksiRbac.siapkanEtiketStokEntri), isTrue);
      expect(allowed(ttk, AksiRbac.jualObtBebasDanBayar), isTrue);
      expect(allowed(ttk, AksiRbac.bukaTutupShift), isTrue);

      expect(allowed(ttk, AksiRbac.skriningDanSerahObatKeras), isFalse);
      expect(allowed(ttk, AksiRbac.tandaTanganSp), isFalse);
      expect(allowed(ttk, AksiRbac.terimaNpp), isFalse);
      expect(allowed(ttk, AksiRbac.salinanResepDanIter), isFalse);
      expect(allowed(ttk, AksiRbac.buatPiutang), isFalse);
      expect(allowed(ttk, AksiRbac.registerNpp), isFalse);
      expect(
        allowed(ttk, AksiRbac.finalisasiSelisihAtauVoidTerkendali),
        isFalse,
      );
    });

    test('Kasir hanya menjual bebas dan menutup shift miliknya', () {
      expect(allowed(kasir, AksiRbac.jualObtBebasDanBayar), isTrue);
      expect(
        allowed(kasir, AksiRbac.bukaTutupShift, target: kasir.id),
        isTrue,
      );
      expect(
        allowed(kasir, AksiRbac.bukaTutupShift, target: 'orang-lain'),
        isFalse,
      );

      expect(allowed(kasir, AksiRbac.skriningDanSerahObatKeras), isFalse);
      expect(allowed(kasir, AksiRbac.siapkanEtiketStokEntri), isFalse);
      expect(allowed(kasir, AksiRbac.terimaNpp), isFalse);
      expect(allowed(kasir, AksiRbac.buatPiutang), isFalse);
      expect(allowed(kasir, AksiRbac.registerNpp), isFalse);
      expect(allowed(kasir, AksiRbac.finalisasiSelisihAtauVoidTerkendali), isFalse);

      expect(allowed(kasirNonaktif, AksiRbac.jualObtBebasDanBayar), isFalse);
    });
  });

  group('PIN PBKDF2 dan penguncian akun', () {
    test('PIN benar terverifikasi, 5 kali salah mengunci 5 menit', () async {
      final user = await buatPengguna('Kasir PIN', PeranPengguna.kasir);
      expect(user.pinHash, isNot(contains(pin)));
      expect(user.pinIterations, PinHasher.minIterations);

      expect(
        (await penggunaRepo.verifikasiPin(
          penggunaId: user.id,
          pin: pin,
        ))
            .pinFailedCount,
        0,
      );

      for (var i = 1; i < PenggunaRepository.maxPinFailedAttempts; i++) {
        await expectLater(
          penggunaRepo.verifikasiPin(penggunaId: user.id, pin: '000000'),
          throwsA(isA<DomainValidationException>()),
        );
      }
      await expectLater(
        penggunaRepo.verifikasiPin(penggunaId: user.id, pin: '000000'),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains('dikunci'),
          ),
        ),
      );

      await expectLater(
        penggunaRepo.verifikasiPin(penggunaId: user.id, pin: pin),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains('terkunci sementara'),
          ),
        ),
      );

      clockNow = clockNow.add(const Duration(minutes: 6));
      final afterLock =
          await penggunaRepo.verifikasiPin(penggunaId: user.id, pin: pin);
      expect(afterLock.pinFailedCount, 0);
      expect(afterLock.pinLockedUntil, isNull);
    });

    test('APJ wajib memiliki nomor SIPA', () async {
      await expectLater(
        buatPengguna('APJ Tanpa SIPA', PeranPengguna.apj),
        throwsA(isA<DomainValidationException>()),
      );
    });
  });

  group('Siklus shift kasir', () {
    test('Cetak ulang shift v14 setelah pembaruan dengan selisih kas',
        () async {
      final dir = await Directory.systemTemp.createTemp('apotek-shift-v14-');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/shift.db';
      final lama = await AppDatabase.openAtPath(
        path,
        factory: databaseFactoryFfiNoIsolate,
        version: 14,
      );
      late final String shiftId;
      try {
        final apj = await PenggunaRepository(lama, clock: () => clockNow)
            .buatPengguna(
          nama: 'APJ Shift Lama',
          peran: PeranPengguna.apj,
          pin: pin,
          nomorSipa: 'SIPA-LAMA',
          sipaKadaluarsa: '2028-12-31',
          pinIterationsOverride: PinHasher.minIterations,
        );
        final repoLama = ShiftRepository(lama, clock: () => clockNow);
        shiftId = (await repoLama.bukaShift(
          penggunaId: apj.id,
          modalAwal: 9000,
        )).id;
        await repoLama.tutupShift(
          shiftId: shiftId,
          aktorId: apj.id,
          kasFisik: 8000,
          catatan: 'Selisih uji riwayat lama',
        );
      } finally {
        await lama.close();
      }

      final terbaru = await AppDatabase.openAtPath(
        path,
        factory: databaseFactoryFfiNoIsolate,
      );
      addTearDown(terbaru.close);
      final riwayat =
          await ShiftRepository(terbaru).hitungRingkasanShift(shiftId);
      final lines = EtiketAndDocsPdfLayout.beritaAcaraShiftLines(
        ringkasan: riwayat,
        pengaturan: await PengaturanRepository(terbaru).getPengaturan(),
      ).map((line) => line.text);
      expect(lines, containsAll([
        'Ekspektasi Kas    : Rp 9.000',
        'Kas Fisik         : Rp 8.000',
        'Selisih Kas       : -Rp 1.000',
        'Catatan: Selisih uji riwayat lama',
      ]));
      expect(riwayat.shift.selisihKas, -1000);
      expect(lines.where((line) => line.startsWith('Setoran titipan dari laci')),
          isEmpty);
    });

    test('Buka, tolak shift ganda, validasi selisih, tutup, dan audit',
        () async {
      final apj = await buatPengguna(
        'Apt. Rina',
        PeranPengguna.apj,
        nomorSipa: 'SIPA-001',
      );
      final kasir = await buatPengguna(
        'Kasir Dedi',
        PeranPengguna.kasir,
        aktorId: apj.id,
      );

      final shift = await shiftRepo.bukaShift(
        penggunaId: kasir.id,
        modalAwal: 150000,
        apotekerJagaId: apj.id,
        pinVerifikasi: pin,
      );
      expect(shift.status, StatusShift.buka);
      expect(shift.nomorShift, startsWith('SFT'));
      expect(shift.apotekerJagaId, apj.id);

      await expectLater(
        shiftRepo.bukaShift(
          penggunaId: kasir.id,
          modalAwal: 10000,
          pinVerifikasi: pin,
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains('Masih ada shift aktif'),
          ),
        ),
      );

      final ringkasan = await shiftRepo.hitungRingkasanShift(shift.id);
      expect(ringkasan.ekspektasiKas, 150000);
      expect(ringkasan.jumlahTransaksi, 0);

      await expectLater(
        shiftRepo.tutupShift(
          shiftId: shift.id,
          aktorId: kasir.id,
          kasFisik: 140000,
        ),
        throwsA(
          isA<DomainValidationException>().having(
            (e) => e.message,
            'pesan',
            contains('Catatan wajib'),
          ),
        ),
      );

      final ditutup = await shiftRepo.tutupShift(
        shiftId: shift.id,
        aktorId: kasir.id,
        kasFisik: 140000,
        catatan: 'Uang kembalian kurang Rp 10.000',
      );
      expect(ditutup.shift.status, StatusShift.ditutup);
      expect(ditutup.shift.kasFisik, 140000);
      expect(ditutup.shift.selisihKas, -10000);
      expect(await shiftRepo.getShiftAktif(), isNull);

      final audits = await penggunaRepo.listAuditLogs(limit: 100);
      expect(audits.map((a) => a.aksi), contains('buka_shift'));
      expect(audits.map((a) => a.aksi), contains('tutup_shift'));
    });

    test('Kasir tidak boleh membuka shift atas nama petugas lain', () async {
      final apj = await buatPengguna(
        'Apt. Sari',
        PeranPengguna.apj,
        nomorSipa: 'SIPA-002',
      );
      final kasir1 = await buatPengguna(
        'Kasir Satu',
        PeranPengguna.kasir,
        aktorId: apj.id,
      );
      final kasir2 = await buatPengguna(
        'Kasir Dua',
        PeranPengguna.kasir,
        aktorId: apj.id,
      );

      final shift = await shiftRepo.bukaShift(
        penggunaId: kasir2.id,
        modalAwal: 50000,
        pinVerifikasi: pin,
      );
      await expectLater(
        shiftRepo.tutupShift(
          shiftId: shift.id,
          aktorId: kasir1.id,
          kasFisik: 50000,
        ),
        throwsA(isA<DomainValidationException>()),
      );
    });
  });
}
