import '../enums/fase4_enums.dart';
import '../enums/farmasi_enums.dart';
import '../models/domain_exceptions.dart';
import '../models/pengguna.dart';

class RbacCheckResult {
  const RbacCheckResult({
    required this.allowed,
    this.reason,
  });

  final bool allowed;
  final String? reason;
}

class RbacEvaluator {
  /// Mengevaluasi matriks kewenangan 4 peran x 9 aksi sesuai UU 17/2023 Pasal 145(1) & 436
  /// serta Permenkes 5/2026 Pasal 77(3).
  static RbacCheckResult check({
    required Pengguna aktor,
    required AksiRbac aksi,
    DateTime? now,
    String? targetShiftOwnerId,
    String? targetPetugasId,
  }) {
    final effectiveNow = now ?? DateTime.now();
    if (!aktor.isAktif) {
      return RbacCheckResult(
        allowed: false,
        reason:
            'Akun ${aktor.nama} sedang nonaktif sehingga tidak dapat melakukan "${aksi.label}". Hubungi APJ untuk aktivasi.',
      );
    }

    switch (aksi) {
      case AksiRbac.skriningDanSerahObatKeras:
        if (aktor.peran == PeranPengguna.apj) {
          return const RbacCheckResult(allowed: true);
        }
        if (aktor.peran == PeranPengguna.apotekerPendamping) {
          if (aktor.hasValidSipaOn(effectiveNow)) {
            return const RbacCheckResult(allowed: true);
          }
          return RbacCheckResult(
            allowed: false,
            reason:
                'Ditolak: Apoteker Pendamping (${aktor.nama}) belum memiliki nomor SIPA aktif atau SIPA telah kedaluwarsa untuk "${aksi.label}". Wewenang: ${aksi.pihakBerwenang}.',
          );
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak berwenang melakukan "${aksi.label}" (UU 17/2023 & Permenkes 5/2026). Wewenang: ${aksi.pihakBerwenang}.',
        );

      case AksiRbac.tandaTanganSp:
        if (aktor.peran == PeranPengguna.apj) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak berwenang "${aksi.label}". Hanya ${aksi.pihakBerwenang} yang berwenang.',
        );

      case AksiRbac.terimaNpp:
        if (aktor.peran == PeranPengguna.apj) {
          return const RbacCheckResult(allowed: true);
        }
        if (aktor.peran == PeranPengguna.apotekerPendamping &&
            aktor.delegasiTerimaNpp &&
            aktor.hasValidSipaOn(effectiveNow)) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak memiliki kewenangan/delegasi tertulis aktif untuk "${aksi.label}". Wewenang: ${aksi.pihakBerwenang}.',
        );

      case AksiRbac.salinanResepDanIter:
        if (aktor.peran == PeranPengguna.apj) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak berwenang "${aksi.label}". Hanya ${aksi.pihakBerwenang} yang dapat menandatangani salinan resep/iter.',
        );

      case AksiRbac.bacaUsulBelanja:
      case AksiRbac.siapkanEtiketStokEntri:
      case AksiRbac.bacaDanSiapkanSwamedikasi:
        if (aktor.peran.isTenagaKefarmasian) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Kasir non-kefarmasian (${aktor.nama}) tidak berwenang "${aksi.label}". Wewenang: ${aksi.pihakBerwenang}.',
        );

      case AksiRbac.jualObtBebasDanBayar:
      case AksiRbac.bukaSwamedikasi:
        return const RbacCheckResult(allowed: true);

      case AksiRbac.putusSwamedikasi:
        if (aktor.peran.isApoteker) {
          return const RbacCheckResult(allowed: true);
        }
        return const RbacCheckResult(
          allowed: false,
          reason: 'Putusan Swamedikasi memerlukan PIN APJ atau Apoteker Pendamping.',
        );

      case AksiRbac.finalisasiSelisihAtauVoidTerkendali:
      case AksiRbac.putusSengketaReturTunai:
        if (aktor.peran == PeranPengguna.apj) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak berwenang "${aksi.label}". Wajib otorisasi ${aksi.pihakBerwenang}.',
        );

      case AksiRbac.bukaTutupShift:
        if (aktor.peran == PeranPengguna.kasir &&
            targetShiftOwnerId != null &&
            targetShiftOwnerId != aktor.id) {
          return RbacCheckResult(
            allowed: false,
            reason:
                'Ditolak: Kasir (${aktor.nama}) hanya boleh menutup shift miliknya sendiri. Untuk menutup shift petugas lain, gunakan akun APJ atau Apoteker.',
          );
        }
        return const RbacCheckResult(allowed: true);

      case AksiRbac.buatPiutang:
        if (aktor.peran.isApoteker) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak berwenang "${aksi.label}". Hanya ${aksi.pihakBerwenang} yang dapat membuat piutang baru; TTK/Kasir hanya melihat piutang dan menerima pelunasan.',
        );

      case AksiRbac.bacaLaporanKeuangan:
        if (aktor.peran.isApoteker) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak berwenang "${aksi.label}". Kasir dan TTK tidak dapat membuka laporan keuangan; hanya ${aksi.pihakBerwenang}.',
        );

      case AksiRbac.registerNpp:
        if (aktor.peran.isApoteker) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak berwenang "${aksi.label}". Register obat terkendali hanya dapat dibuka/diekspor oleh ${aksi.pihakBerwenang}.',
        );

      case AksiRbac.kelolaAkunKas:
        if (aktor.peran == PeranPengguna.apj) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak berwenang "${aksi.label}". Hanya ${aksi.pihakBerwenang} yang dapat menambah/mengubah akun kas.',
        );

      case AksiRbac.kelolaRak:
        if (aktor.peran == PeranPengguna.apj) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak berwenang "${aksi.label}". Hanya ${aksi.pihakBerwenang} yang dapat menambah/mengubah master rak.',
        );

      case AksiRbac.bacaBukuKas:
        if (aktor.peran.isApoteker) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak berwenang "${aksi.label}". Kasir/TTK tidak dapat membuka buku kas; hanya ${aksi.pihakBerwenang}.',
        );

      case AksiRbac.bacaSerahTerimaShift:
        if (aktor.peran.isApoteker) {
          return const RbacCheckResult(allowed: true);
        }
        if (aktor.peran == PeranPengguna.kasir) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak berwenang "${aksi.label}". Hanya ${aksi.pihakBerwenang}.',
        );

      case AksiRbac.absenSendiri:
        if (aktor.peran == PeranPengguna.kasir &&
            targetPetugasId != null &&
            targetPetugasId != aktor.id) {
          return RbacCheckResult(
            allowed: false,
            reason:
                'Ditolak: Kasir (${aktor.nama}) hanya boleh mencatat absensi miliknya sendiri.',
          );
        }
        return const RbacCheckResult(allowed: true);

      case AksiRbac.koreksiAbsensi:
      case AksiRbac.setujuiJadwal:
      case AksiRbac.kelolaTargetPenjualan:
      case AksiRbac.koreksiPoinMember:
        if (aktor.peran == PeranPengguna.apj) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak berwenang "${aksi.label}". Hanya ${aksi.pihakBerwenang}.',
        );

      case AksiRbac.kelolaJadwal:
        if (aktor.peran.isApoteker) {
          return const RbacCheckResult(allowed: true);
        }
        return RbacCheckResult(
          allowed: false,
          reason:
              'Ditolak: Peran ${aktor.peran.label} (${aktor.nama}) tidak berwenang "${aksi.label}". Wewenang: ${aksi.pihakBerwenang}.',
        );

      case AksiRbac.kelolaMemberPoin:
        return const RbacCheckResult(allowed: true);
    }
  }

  static void assertAllowed({
    required Pengguna aktor,
    required AksiRbac aksi,
    DateTime? now,
    String? targetShiftOwnerId,
    String? targetPetugasId,
  }) {
    final res = check(
      aktor: aktor,
      aksi: aksi,
      now: now,
      targetShiftOwnerId: targetShiftOwnerId,
      targetPetugasId: targetPetugasId,
    );
    if (!res.allowed) {
      throw AuthorizationException(
        res.reason ??
            'Aksi "${aksi.label}" ditolak. Wewenang: ${aksi.pihakBerwenang}.',
      );
    }
  }

  static bool isPharmacistAuthorizedForShift(Pengguna? user, DateTime now) {
    if (user == null || !user.isAktif) return false;
    if (user.peran == PeranPengguna.apj) return true;
    if (user.peran == PeranPengguna.apotekerPendamping) {
      return user.hasValidSipaOn(now);
    }
    return false;
  }

  static bool shiftHasAuthorizedPharmacist({
    required Pengguna shiftOwner,
    Pengguna? apotekerJaga,
    required DateTime now,
  }) {
    return isPharmacistAuthorizedForShift(shiftOwner, now) ||
        isPharmacistAuthorizedForShift(apotekerJaga, now);
  }

  /// Apakah item obat tergolong obat keras / NPP / psikotropika / OOT keras
  /// yang wajib resep terskrin & wajib kehadiran Apoteker pada shift aktif.
  static bool requiresPharmacistAndPrescription({
    required GolonganObat golonganObat,
    required JenisSp jenisSp,
    required bool wajibResep,
    required bool isOwa,
  }) {
    if (golonganObat.isNpp ||
        jenisSp == JenisSp.narkotika ||
        jenisSp == JenisSp.psikotropika) {
      return true;
    }
    if (golonganObat == GolonganObat.keras) {
      if (jenisSp == JenisSp.oot || jenisSp == JenisSp.prekursor) {
        return true;
      }
      // Obat keras non-OWA wajib resep terskrin dan kehadiran Apoteker.
      return !isOwa || wajibResep;
    }
    return wajibResep;
  }
}
