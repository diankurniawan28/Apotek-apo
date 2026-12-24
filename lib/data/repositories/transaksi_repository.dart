import 'dart:async';

import 'resep_repository.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../domain/enums/farmasi_enums.dart';
import '../../domain/enums/fase4_enums.dart';
import '../../domain/enums/kasir_enums.dart';
import '../../domain/models/batch_obat.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/keuangan.dart';
import '../../domain/models/mutasi_stok.dart';
import '../../domain/models/obat.dart';
import '../../domain/models/pengguna.dart';
import '../../domain/models/resep.dart';
import '../../domain/models/shift_kasir.dart';
import '../../domain/models/transaksi.dart';
import '../../domain/utils/alert_evaluator.dart';
import '../../domain/utils/fefo_allocator.dart';
import '../../domain/utils/kepatuhan_evaluator.dart';
import '../../domain/utils/pembayaran_calculator.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../../domain/utils/retur_calculator.dart';
import '../../domain/utils/rupiah.dart';
import '../../domain/utils/satuan_converter.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../db/app_database.dart';
import 'fase4_db_helper.dart';
import 'jurnal_repository.dart';
import 'mutasi_stok_writer.dart';
import 'pengaturan_repository.dart';
import 'retur_luar_shift.dart';
import 'shift_repository.dart';
import 'swamedikasi_repository.dart';
import 'sync_db_helper.dart';

class TransaksiRepository {
  TransaksiRepository(
    this._appDb, {
    PengaturanRepository? pengaturanRepository,
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _pengaturanRepository = pengaturanRepository ??
            PengaturanRepository(_appDb, clock: clock),
        _jurnalRepository = JurnalRepository(_appDb, uuid: uuid, clock: clock),
        _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final AppDatabase _appDb;
  final PengaturanRepository _pengaturanRepository;
  final JurnalRepository _jurnalRepository;
  final Uuid _uuid;
  final DateTime Function() _clock;

  /// Dipicu setelah transaksi penjualan benar-benar COMMIT; pemiliknya
  /// (koordinator auto-sync) yang menangani kegagalan sinkronisasi.
  void Function()? onPenjualanTersimpan;

  Database get _db => _appDb.db;

  SwamedikasiRepository get swamedikasi => SwamedikasiRepository(_appDb, clock: _clock);

  Future<TransaksiDetail> simpanPenjualan({
    required List<CartItemRequest> items,
    required InfoFarmasiInput infoFarmasi,
    required MetodeBayar metodeBayar,
    int diskonNota = 0,
    int? totalDisetujui,
    int? nominalDiterima,
    String? referensiPembayaran,
    String? namaKasir,
    String? catatan,
    int pajakNominal = 0,
    int tuslahEmbalase = 0,
    String? shiftId,
    String? petugasId,
    String? resepId,
    String? versiDiperiksa,
    DateTime? waktuTransaksiOverride,
  }) async {
    if (items.isEmpty) {
      throw const DomainValidationException('Keranjang penjualan tidak boleh kosong.');
    }

    final now = waktuTransaksiOverride ?? _clock();
    final waktuStr = formatWaktuMutasi(now);
    final nowIso = now.toUtc().toIso8601String();

    return _runSaleWithUniqueRetry(
      items: items,
      infoFarmasi: infoFarmasi,
      metodeBayar: metodeBayar,
      diskonNota: diskonNota,
      totalDisetujui: totalDisetujui,
      nominalDiterima: nominalDiterima,
      referensiPembayaran: referensiPembayaran,
      namaKasir: namaKasir,
      catatan: catatan,
      pajakNominal: pajakNominal,
      tuslahEmbalase: tuslahEmbalase,
      shiftId: shiftId,
      petugasId: petugasId,
      resepId: resepId,
      versiDiperiksa: versiDiperiksa,
      now: now,
      waktuStr: waktuStr,
      nowIso: nowIso,
    );
  }

  Future<({List<CartItemRequest> items, RingkasanPembayaran ringkasan})>
      tinjauPembayaranSwamedikasi(List<CartItemRequest> items, MetodeBayar metodeBayar) =>
      _db.transaction((txn) async {
        final pengaturan = await _pengaturanRepository.getPengaturanInExecutor(txn);
        final mutakhir = <CartItemRequest>[];
        for (final item in items) {
          mutakhir.add(CartItemRequest(
            obat: item.obat,
            satuan: await _bacaSatuanKasir(txn, item.obat, item.satuan),
            qtyInput: item.qtyInput,
            diskonItem: item.diskonItem,
          ));
        }
        final ringkasan = hitungRingkasanPembayaran(
          subtotalItems: [for (final item in mutakhir) item.qtyInput * item.satuan.hargaJual - item.diskonItem],
          diskonNota: 0,
          metodeBayar: metodeBayar,
          kelipatanPembulatanTunai: pengaturan.pembulatanTunaiKelipatan,
          pratinjau: true,
        );
        return (items: mutakhir, ringkasan: ringkasan);
      });

  Future<Map<int, List<MutasiStok>>> _bahanTerpakai(
    DatabaseExecutor db,
    Resep resep,
    List<ResepItem> items,
    List<Racikan> selesai,
    List<CartItemRequest> cart,
  ) async {
    const ambigu = DomainValidationException(
      'Jejak bahan racikan tidak cocok. Periksa satuan, batch dan mutasi sebelum menyerahkan resep.',
    );
    final hasil = <int, List<MutasiStok>>{};
    final racikan = items.where((item) => item.isRacikan);
    if (selesai.length != racikan.length) {
      throw ambigu;
    }
    for (final item in racikan) {
      final cocok = selesai.where((r) => r.resepItemId == item.id);
      final baris = [
        for (var i = 0; i < cart.length; i++)
          if (cart[i].obat.id == item.obatId && cart[i].satuan.id == item.satuanId) i,
      ];
      if (cocok.length != 1 || baris.length != 1 ||
          item.qtyDisiapkanDasar != item.qtyDasar) {
        throw ambigu;
      }
      final rows = await db.rawQuery('''
        SELECT m.*, b.qty_dasar AS dipakai, b.obat_id AS bahan, b.batch_id AS lot,
          (SELECT COUNT(*) FROM racikan_bahan x WHERE x.mutasi_id = m.id) AS tautan
        FROM racikan_bahan b
        LEFT JOIN mutasi_stok m ON m.id = b.mutasi_id
        WHERE b.racikan_id = ?
        ORDER BY b.urutan_baris
      ''', [cocok.single.id]);
      var jumlah = 0;
      for (final row in rows) {
        if (row['tautan'] != 1 || row['bahan'] != item.obatId ||
            row['obat_id'] != item.obatId || row['lot'] != row['batch_id'] ||
            row['jenis_mutasi'] != 'pemakaian_racikan' ||
            row['jenis_ref'] != 'racikan' || row['no_dokumen_ref'] != resep.nomorResep ||
            row['dipakai'] != row['qty_keluar'] ||
            row['efek_stok_aktif'] != -(row['dipakai'] as int)) {
          throw ambigu;
        }
        final mutasi = MutasiStok.fromDbMap(row);
        jumlah += mutasi.qtyKeluar;
        (hasil[baris.single] ??= []).add(mutasi);
      }
      if (jumlah != item.qtyDasar) {
        throw ambigu;
      }
    }
    return hasil;
  }

  void _pisahkanRacikan(
    List<CartItemRequest> cart,
    List<int> subtotal,
    Map<int, List<MutasiStok>> bahan,
  ) {
    for (final entry in bahan.entries) {
      final i = entry.key;
      final baris = cart[i];
      final jumlah = entry.value.fold<int>(0, (n, m) => n + m.qtyKeluar);
      final faktor = baris.satuan.faktorKeDasar;
      if (jumlah % faktor != 0 || jumlah > baris.qtyInput * faktor) {
        throw const DomainValidationException('Satuan racikan tidak dapat dipisahkan. Periksa resep.');
      }
      final racik = jumlah ~/ faktor;
      final biasa = baris.qtyInput - racik;
      if (biasa == 0) continue;
      final diskon = (BigInt.from(baris.diskonItem) * BigInt.from(racik) ~/
          BigInt.from(baris.qtyInput)).toInt();
      CartItemRequest bagian(int qty, int potongan) => CartItemRequest(
        obat: baris.obat, satuan: baris.satuan, qtyInput: qty, diskonItem: potongan,
      );
      cart[i] = bagian(racik, diskon);
      cart.add(bagian(biasa, baris.diskonItem - diskon));
      subtotal[i] = racik * baris.satuan.hargaJual - diskon;
      subtotal.add(biasa * baris.satuan.hargaJual - (baris.diskonItem - diskon));
    }
  }

  Future<void> _cekPembalikanRacikan(DatabaseExecutor db, TransaksiDetail detail) async {
    if (detail.transaksi.resepId == null) return;
    final rows = await db.rawQuery('''
      SELECT 1 FROM resep_item ri JOIN racikan r ON r.resep_item_id = ri.id
      WHERE ri.resep_id = ? AND r.status_racikan = 'selesai' LIMIT 1
    ''', [detail.transaksi.resepId]);
    if (rows.isNotEmpty) {
      throw const DomainValidationException(
        'Nota berisi racikan selesai. Pembatalan nota diblokir agar bahan tidak kembali ke stok.',
      );
    }
  }

  Future<SatuanObat> _bacaSatuanKasir(DatabaseExecutor db, Obat obat, SatuanObat input) async {
    final rows = await db.query('satuan_obat',
      where: 'id = ? AND obat_id = ?', whereArgs: [input.id, obat.id], limit: 1,
    );
    if (rows.isEmpty) {
      throw DomainValidationException(
        'Satuan "${input.namaSatuan}" untuk "${obat.namaObat}" tidak ditemukan.',
      );
    }
    return SatuanObat.fromDbMap(rows.single);
  }

  Future<TransaksiDetail> simpanPenyerahanSwamedikasi({
    required PenyerahanSwamedikasi penyerahan,
    required List<CartItemRequest> items,
    required MetodeBayar metodeBayar,
    required int totalDisetujui,
    required int nominalDiterima,
    bool konfirmasiCekLasa = false,
  }) {
    if (items.isEmpty) {
      throw const DomainValidationException('Pilih obat yang diserahkan.');
    }
    if (!MetodeBayar.metodeUangMasuk.contains(metodeBayar)) {
      throw const DomainValidationException('Pilih pembayaran Tunai, Transfer, atau QRIS.');
    }
    final now = _clock();
    return _runSaleWithUniqueRetry(
      items: items,
      infoFarmasi: InfoFarmasiInput(konfirmasiCekLasa: konfirmasiCekLasa),
      metodeBayar: metodeBayar,
      diskonNota: 0,
      nominalDiterima: nominalDiterima,
      referensiPembayaran: null,
      namaKasir: null,
      catatan: null,
      pajakNominal: 0,
      tuslahEmbalase: 0,
      shiftId: null,
      petugasId: null,
      resepId: null,
      now: now,
      waktuStr: formatWaktuMutasi(now),
      nowIso: now.toUtc().toIso8601String(),
      penyerahan: penyerahan,
      totalDisetujui: totalDisetujui,
    );
  }

  Future<TransaksiDetail> _runSaleWithUniqueRetry({
    required List<CartItemRequest> items,
    required InfoFarmasiInput infoFarmasi,
    required MetodeBayar metodeBayar,
    required int diskonNota,
    required int? nominalDiterima,
    required String? referensiPembayaran,
    required String? namaKasir,
    required String? catatan,
    required int pajakNominal,
    required int tuslahEmbalase,
    required String? shiftId,
    required String? petugasId,
    required String? resepId,
    String? versiDiperiksa,
    required DateTime now,
    required String waktuStr,
    required String nowIso,
    PenyerahanSwamedikasi? penyerahan,
    int? totalDisetujui,
  }) async {
    for (var attempt = 0; attempt <= 3; attempt++) {
      var hakDipakai = false;
      try {
        final detail = await _db.transaction((txn) async {
      final pengaturan =
          await _pengaturanRepository.getPengaturanInExecutor(txn);
      final hasV7 = await hasV7Fase4Schema(txn);
      final rbacActive = await hasActivePenggunaInExecutor(txn);

      Pengguna? petugas;
      if (penyerahan != null) {
        final siap = await swamedikasi.siapkanPenyerahan(txn, penyerahan);
        final sebelumnya = siap.layanan.transaksiId;
        if (sebelumnya != null) {
          return (await _getTransaksiDetailInExecutor(txn, sebelumnya))!;
        }
        petugas = siap.apoteker;
      }

      if (petugasId != null && petugasId.trim().isNotEmpty) {
        petugas = await loadPenggunaInExecutor(txn, petugasId);
        if (petugas == null) {
          throw const AuthorizationException('Petugas kasir tidak ditemukan.');
        }
      }

      ShiftKasir? activeShift;
      if (penyerahan != null) {
        activeShift = await ShiftRepository.getShiftAktifInExecutor(txn);
        if (activeShift == null) {
          throw const DomainValidationException('Buka shift perangkat ini sebelum mencatat penyerahan.');
        }
      } else if (shiftId != null && shiftId.trim().isNotEmpty) {
        final shiftRows = await txn.query(
          'shift_kasir',
          where: 'id = ?',
          whereArgs: <Object?>[shiftId],
          limit: 1,
        );
        if (shiftRows.isEmpty) {
          throw const DomainValidationException('Shift kasir tidak ditemukan.');
        }
        activeShift = ShiftKasir.fromDbMap(shiftRows.first);
        if (activeShift.status != StatusShift.buka) {
          throw DomainValidationException(
            'Shift ${activeShift.nomorShift} sudah ditutup. Buka shift baru sebelum mencatat transaksi.',
          );
        }
        petugas ??= await loadPenggunaInExecutor(txn, activeShift.penggunaId);
      } else if (rbacActive) {
        throw const DomainValidationException(
          'Pilih dan buka shift kasir aktif terlebih dahulu sebelum mencatat transaksi.',
        );
      }

      if (rbacActive && petugas == null) {
        throw const AuthorizationException(
          'Petugas kasir wajib ditentukan saat sistem pengguna/RBAC aktif.',
        );
      }

      final kasirFinal = (namaKasir ?? '').trim().isNotEmpty
          ? namaKasir!.trim()
          : (petugas?.nama ?? pengaturan.namaKasirDefault);

      // Muat ulang master obat & satuan dari SQLite agar harga/status selalu otoritatif.
      final verifiedItems = <CartItemRequest>[];
      final subtotalItems = <int>[];

      for (final req in items) {
        if (req.qtyInput <= 0) {
          throw const DomainValidationException('Jumlah item harus lebih dari 0.');
        }
        validateRupiah(req.diskonItem, fieldName: 'Diskon item');

        final obatRows = await txn.query(
          'obat',
          where: 'id = ?',
          whereArgs: <Object?>[req.obat.id],
          limit: 1,
        );
        if (obatRows.isEmpty) {
          throw DomainValidationException(
            'Obat "${req.obat.namaObat}" tidak ditemukan.',
          );
        }
        if (penyerahan != null && !await SwamedikasiRepository.obatLayak(txn, req.obat.id)) {
          throw const DomainValidationException('Golongan atau status obat tidak memenuhi syarat Swamedikasi.');
        }
        final obat = Obat.fromDbMap(obatRows.first);
        if (!obat.isAktif) {
          throw DomainValidationException(
            'Obat "${obat.namaObat}" sedang diarsipkan dan tidak dapat dijual.',
          );
        }
        if (!obat.statusDijual) {
          throw DomainValidationException(
            'Obat "${obat.namaObat}" berstatus Tidak Dijual.',
          );
        }
        await assertCompanionAllowedForControlledObat(
          txn,
          obat: obat,
          actionLabel: 'Penjualan kasir',
        );

        final satuan = await _bacaSatuanKasir(txn, obat, req.satuan);
        if (satuan.hargaJual != req.satuan.hargaJual ||
            satuan.faktorKeDasar != req.satuan.faktorKeDasar) {
          if (penyerahan != null) throw const TagihanSwamedikasiBerubah();
          throw const DomainValidationException(
            'Tagihan berubah. Kembali ke keranjang dan konfirmasi ulang sebelum membayar.',
          );
        }
        final gross = req.qtyInput * satuan.hargaJual;
        if (req.diskonItem > gross) {
          throw DomainValidationException(
            'Diskon item "${obat.namaObat}" melebihi subtotal item.',
          );
        }

        verifiedItems.add(
          CartItemRequest(
            obat: obat,
            satuan: satuan,
            qtyInput: req.qtyInput,
            diskonItem: req.diskonItem,
          ),
        );
        subtotalItems.add(gross - req.diskonItem);
      }

      // Bug v0.6.3 #1: subtotal Rp0 (semua item harga 0 / gratis penuh) tidak
      // punya muatan ekonomi dan jurnal nota minimal 2 baris bernilai akan
      // menolaknya dengan pesan teknis. Tolak lebih awal dengan pesan yang
      // jelas bagi kasir. Diskon nota 100% tetap boleh (subtotal > 0).
      // Audit tambahan: bila totalBayar > 0 dari tuslah/embalase atau pajak
      // eksplisit mode PKP, transaksi tetap sah (jasa bernilai) dan tidak
      // ditolak.
      final pajakEfektif = pengaturan.modePkp ? pajakNominal : 0;
      if (subtotalItems.fold<int>(0, (s, v) => s + v) == 0 &&
          tuslahEmbalase <= 0 &&
          pajakEfektif <= 0) {
        throw const DomainValidationException(
          'Penjualan ditolak: tidak ada item bernilai. Subtotal Rp0 '
          '(semua item berharga 0) tidak dapat dicatat sebagai transaksi.',
        );
      }

      final evaluasi = evaluasiKepatuhanKeranjang(verifiedItems);

      final effectiveResepId = (resepId ?? infoFarmasi.resepId)?.trim();
      final hasObatKerasAtauNpp = verifiedItems.any(
        (req) => RbacEvaluator.requiresPharmacistAndPrescription(
          golonganObat: req.obat.golonganObat,
          jenisSp: req.obat.jenisSp,
          wajibResep: req.obat.wajibResep,
          isOwa: req.obat.isOwa,
        ),
      );

      if (rbacActive || petugas != null || activeShift != null) {
        if (petugas != null) {
          RbacEvaluator.assertAllowed(
            aktor: petugas,
            aksi: hasObatKerasAtauNpp
                ? AksiRbac.skriningDanSerahObatKeras
                : AksiRbac.jualObtBebasDanBayar,
            now: now,
          );
        }
        if (activeShift != null && hasObatKerasAtauNpp) {
          final shiftOwner =
              await loadPenggunaInExecutor(txn, activeShift.penggunaId);
          final apotekerJaga = activeShift.apotekerJagaId == null
              ? null
              : await loadPenggunaInExecutor(txn, activeShift.apotekerJagaId!);
          final adaApoteker = shiftOwner != null &&
              RbacEvaluator.shiftHasAuthorizedPharmacist(
                shiftOwner: shiftOwner,
                apotekerJaga: apotekerJaga,
                now: now,
              );
          if (!adaApoteker) {
            throw const AuthorizationException(
              'Ditolak: Shift berjalan tanpa Apoteker ber-SIPA aktif. Penyerahan obat keras/NPP/psikotropika diblokir (UU 17/2023 & Permenkes 5/2026); penjualan OBT/obat bebas tetap diperbolehkan.',
            );
          }
        }
        if (hasObatKerasAtauNpp &&
            (effectiveResepId == null || effectiveResepId.isEmpty)) {
          throw const DomainValidationException(
            'Ditolak: Penjualan obat keras/NPP/psikotropika/OOT keras hanya boleh melalui Resep berstatus Terskrin.',
          );
        }
      }

      var bahanPerBaris = <int, List<MutasiStok>>{};
      Resep? linkedResep;
      late Map<String, Object?> barisResepAsli;
      if (effectiveResepId != null && effectiveResepId.isNotEmpty) {
        if (!hasV7) {
          throw const DomainValidationException('Data resep tidak tersedia. Pembayaran dibatalkan.');
        }
        final resepRows = await txn.query(
          'resep',
          where: 'id = ?',
          whereArgs: <Object?>[effectiveResepId],
          limit: 1,
        );
        if (resepRows.isEmpty) {
          throw const DomainValidationException(
            'Resep yang ditautkan ke transaksi tidak ditemukan.',
          );
        }
        barisResepAsli = resepRows.first;
        linkedResep = Resep.fromDbMap(barisResepAsli);
        if (linkedResep.status != StatusResep.terskrin) {
          throw DomainValidationException(
            'Resep ${linkedResep.nomorResep} berstatus ${linkedResep.status.label}. Hanya resep berstatus Terskrin yang dapat diserahkan.',
          );
        }
        final racRows = await txn.rawQuery('''
          SELECT rc.*
          FROM racikan rc
          JOIN resep_item ri ON ri.id = rc.resep_item_id
          WHERE ri.resep_id = ? AND rc.status_racikan = 'selesai'
        ''', <Object?>[linkedResep.id]);
        for (final rRow in racRows) {
          final rac = Racikan.fromDbMap(rRow);
          if (rac.isBudExpiredOn(now)) {
            throw DomainValidationException(
              'Racikan pada resep ${linkedResep.nomorResep} telah melewati BUD (${rac.budTanggal}) sehingga tidak boleh diserahkan. Pindahkan ke karantina/pemusnahan.',
            );
          }
        }
        final barisResep = await txn.rawQuery('''
          SELECT ri.*, s.id AS satuan_valid
          FROM resep_item ri
          LEFT JOIN satuan_obat s ON s.id = ri.satuan_id AND s.obat_id = ri.obat_id
          WHERE ri.resep_id = ?
        ''', [linkedResep.id]);
        if (barisResep.any((row) => row['satuan_valid'] == null)) {
          throw const DomainValidationException(
            'Satuan resep tidak cocok dengan obat. Periksa master obat.',
          );
        }
        final resepItems = barisResep.map(ResepItem.fromDbMap).toList();
        evaluasi.validasiPenyerahanPenuh(resepItems, verifiedItems);
        bahanPerBaris = await _bahanTerpakai(txn, linkedResep, resepItems,
            racRows.map(Racikan.fromDbMap).toList(), verifiedItems);
        _pisahkanRacikan(verifiedItems, subtotalItems, bahanPerBaris);
        bool berbeda(String? nilai, String? asli) =>
            nilai != null && nilai.trim() != (asli ?? '').trim();
        if (berbeda(infoFarmasi.namaPasien, linkedResep.namaPasien) ||
            berbeda(infoFarmasi.namaDokter, linkedResep.namaDokter) ||
            berbeda(infoFarmasi.sipDokter, linkedResep.sipDokter) ||
            berbeda(infoFarmasi.tanggalResep, linkedResep.tanggalResep)) {
          throw const DomainValidationException('Identitas berbeda dari resep terskrin. Muat ulang resep.');
        }
        if ((infoFarmasi.noResep ?? '').trim().isEmpty ||
            infoFarmasi.noResep?.trim() != linkedResep.nomorResep ||
            (infoFarmasi.resepId != null && infoFarmasi.resepId != linkedResep.id)) {
          throw const DomainValidationException('Nomor tidak cocok dengan resep terskrin.');
        }
        if (!infoFarmasi.itemJumlahSesuaiResep) {
          throw const DomainValidationException('Konfirmasi kesesuaian obat dan jumlah dengan resep.');
        }
      }

      if (linkedResep != null) {
        await ResepRepository(_appDb).periksaSerah(txn, barisResepAsli, versiDiperiksa);
      }
      final effectiveInfoFarmasi = linkedResep != null
          ? InfoFarmasiInput(
              resepId: linkedResep.id,
              noResep: linkedResep.nomorResep,
              tanggalResep: linkedResep.tanggalResep,
              namaDokter: linkedResep.namaDokter,
              sipDokter: linkedResep.sipDokter,
              dokterKontak: linkedResep.telpDokter ?? linkedResep.alamatDokter,
              namaPasien: linkedResep.namaPasien,
              pasienIdentitasRingkas: infoFarmasi.pasienIdentitasRingkas,
              alamatPasien: linkedResep.alamatPasien,
              noHpPasien: linkedResep.noHpPasien,
              usiaPasien: linkedResep.usiaTahun?.toString(),
              noIdentitasPembeli: infoFarmasi.noIdentitasPembeli,
              verifikasiIdentitas18: infoFarmasi.verifikasiIdentitas18,
              verifikasiResepAsli:
                  infoFarmasi.verifikasiResepAsli || linkedResep.resepAsliTersimpan,
              konfirmasiUsia18Wajar: infoFarmasi.konfirmasiUsia18Wajar,
              konfirmasiEdukasiOwa: infoFarmasi.konfirmasiEdukasiOwa,
              konfirmasiCekLasa: infoFarmasi.konfirmasiCekLasa,
              catatanPenyerahan: infoFarmasi.catatanPenyerahan,
              itemJumlahSesuaiResep: infoFarmasi.itemJumlahSesuaiResep,
            )
          : infoFarmasi;

      validateInfoFarmasi(
        evaluasi: evaluasi,
        input: effectiveInfoFarmasi,
        hariIni: now,
      );

      final effectivePajak = pengaturan.modePkp ? pajakNominal : 0;
      if (totalDisetujui != null) {
        final tagihanKini = hitungRingkasanPembayaran(
          subtotalItems: subtotalItems,
          diskonNota: diskonNota,
          metodeBayar: metodeBayar,
          kelipatanPembulatanTunai: pengaturan.pembulatanTunaiKelipatan,
          pajakNominal: effectivePajak,
          tuslahEmbalase: tuslahEmbalase,
          pratinjau: true,
        );
        if (tagihanKini.totalBayar != totalDisetujui) {
          if (penyerahan != null) throw const TagihanSwamedikasiBerubah();
          throw const DomainValidationException(
            'Tagihan berubah. Kembali ke keranjang dan konfirmasi ulang sebelum membayar.',
          );
        }
      }
      final paymentSummary = hitungRingkasanPembayaran(
        subtotalItems: subtotalItems,
        diskonNota: diskonNota,
        metodeBayar: metodeBayar,
        nominalDiterima: nominalDiterima,
        kelipatanPembulatanTunai: pengaturan.pembulatanTunaiKelipatan,
        pajakNominal: effectivePajak,
        tuslahEmbalase: tuslahEmbalase,
      );

      // PPN keluaran kasir mode PKP: harga jual sudah termasuk PPN, jadi bila
      // kasir tidak mengisi pajak eksplisit, pecah DPP nota sendiri
      // (PPN = round(DPP x 11/111), DPP = subtotal - diskonNota) tanpa
      // mengubah total bayar. Pajak eksplisit > 0 tetap diperlakukan di atas
      // subtotal. Bug v0.6.3 #6: basisnya DPP nota setelah diskon nota, bukan
      // subtotal sebelum diskon nota.
      final pkpPajakTermasukSubtotal =
          pengaturan.modePkp && paymentSummary.pajakNominal == 0;
      final dppNota = paymentSummary.subtotal - paymentSummary.diskonNota;
      final pajakKeluaranFinal = pkpPajakTermasukSubtotal
          ? hitungPpnKeluaranDariHargaTermasukPpn(dppNota)
          : paymentSummary.pajakNominal;

      // Siapkan batch & validasi agregasi stok layak jual per obat_id sebelum alokasi FEFO.
      final batchesByObat = <String, List<BatchStokSummary>>{};
      final obatById = <String, Obat>{};
      final runningObatSaldo = <String, int>{};

      for (final req in verifiedItems) {
        final obatId = req.obat.id;
        if (batchesByObat.containsKey(obatId)) continue;
        obatById[obatId] = req.obat;
        final batches = await _fetchBatchSummaries(txn, req.obat, now);
        batchesByObat[obatId] = batches;

        final terpakai = bahanPerBaris.values.expand((list) => list)
            .where((m) => m.obatId == obatId).fold<int>(0, (n, m) => n + m.qtyKeluar);
        final totalRequired = evaluasi.totalQtyDasarPerObat[obatId]! - terpakai;
        if (totalRequired == 0) continue;
        final precheck = previewFefoAllocation(
          batches: batches,
          qtyDasarDiminta: totalRequired,
          hariIni: now,
        );
        if (!precheck.cukup) {
          if (precheck.blockedConflictBatches.isNotEmpty &&
              precheck.totalTersediaLayakJual < totalRequired) {
            throw InsufficientStockException(
              'Stok layak jual "${req.obat.namaObat}" tidak cukup (tersedia ${precheck.totalTersediaLayakJual} ${req.obat.satuanDasar}, diminta $totalRequired ${req.obat.satuanDasar}; ada batch ditahan rekonsiliasi sync).',
            );
          }
          if (precheck.blockedExpiredBatches.isNotEmpty &&
              precheck.totalTersediaLayakJual < totalRequired) {
            throw InsufficientStockException(
              'Stok layak jual "${req.obat.namaObat}" tidak cukup (tersedia ${precheck.totalTersediaLayakJual} ${req.obat.satuanDasar}, diminta $totalRequired ${req.obat.satuanDasar}; batch ED/hari-H diblokir otomatis).',
            );
          }
          throw InsufficientStockException(
            'Stok layak jual "${req.obat.namaObat}" tidak cukup (tersedia ${precheck.totalTersediaLayakJual} ${req.obat.satuanDasar}, diminta $totalRequired ${req.obat.satuanDasar}).',
          );
        }
        // F2: baca saldo obat aktual (termasuk batch ED non-negatif) lalu clamp >= 0 saat insert mutasi.
        runningObatSaldo[obatId] = await _getSaldoAktifObat(txn, obatId);
      }

      final hasV5 = await hasV5SyncSchema(txn);
      final syncState = hasV5 ? await getSyncStateInExecutor(txn) : null;
      final nomorNota = await _generateNextDocNumber(
        txn,
        table: 'transaksi',
        column: 'nomor_nota',
        prefix: 'TRX',
        date: now,
      );
      final transaksiId = _uuid.v4();

      final transaksi = Transaksi(
        id: transaksiId,
        nomorNota: nomorNota,
        waktuTransaksi: waktuStr,
        statusTransaksi: StatusTransaksi.selesai,
        subtotal: paymentSummary.subtotal,
        diskonNota: paymentSummary.diskonNota,
        pajakNominal: pajakKeluaranFinal,
        pembulatanNominal: paymentSummary.pembulatanNominal,
        tuslahEmbalase: paymentSummary.tuslahEmbalase,
        totalBayar: paymentSummary.totalBayar,
        metodeBayar: metodeBayar,
        statusBayar: metodeBayar == MetodeBayar.tempo
            ? StatusBayar.belumLunas
            : StatusBayar.lunas,
        totalTagihan: paymentSummary.totalBayar,
        dibayarDp:
            metodeBayar == MetodeBayar.tempo ? 0 : paymentSummary.totalBayar,
        sisaPiutang:
            metodeBayar == MetodeBayar.tempo ? paymentSummary.totalBayar : 0,
        nominalDiterima: paymentSummary.nominalDiterima,
        kembalian: paymentSummary.kembalian,
        referensiPembayaran: referensiPembayaran,
        namaKasir: kasirFinal,
        catatan: catatan,
        shiftId: activeShift?.id,
        petugasId: petugas?.id,
        resepId: linkedResep?.id,
        sourceDeviceId: syncState?.deviceId,
        createdAt: nowIso,
      );
      await txn.insert(
        'transaksi',
        transaksi.toDbMap(includeV5: hasV5, includeV7: hasV7),
      );

      final hasResepFields = evaluasi.requiresResep || linkedResep != null;
      final effectiveVerifId18 =
          (effectiveInfoFarmasi.verifikasiIdentitas18 ?? '').trim().isNotEmpty
              ? effectiveInfoFarmasi.verifikasiIdentitas18
              : (evaluasi.requiresPrekursorOotBtCheck
                  ? effectiveInfoFarmasi.noIdentitasPembeli
                  : null);
      final infoRow = TransaksiInfoFarmasi(
        id: _uuid.v4(),
        transaksiId: transaksiId,
        resepId: hasResepFields ? effectiveInfoFarmasi.resepId : null,
        kategoriKepatuhan: evaluasi.kategori,
        noResep: hasResepFields ? effectiveInfoFarmasi.noResep : null,
        tanggalResep: hasResepFields ? effectiveInfoFarmasi.tanggalResep : null,
        namaDokter: hasResepFields ? effectiveInfoFarmasi.namaDokter : null,
        sipDokter: hasResepFields ? effectiveInfoFarmasi.sipDokter : null,
        dokterKontak: hasResepFields ? effectiveInfoFarmasi.dokterKontak : null,
        namaPasien: effectiveInfoFarmasi.namaPasien,
        pasienIdentitasRingkas: effectiveInfoFarmasi.pasienIdentitasRingkas,
        alamatPasien: effectiveInfoFarmasi.alamatPasien,
        noHpPasien: effectiveInfoFarmasi.noHpPasien,
        usiaPasien: effectiveInfoFarmasi.usiaPasien,
        noIdentitasPembeli: effectiveInfoFarmasi.noIdentitasPembeli,
        verifikasiIdentitas18:
            evaluasi.requiresPrekursorOotBtCheck ? effectiveVerifId18 : null,
        verifikasiResepAsli:
            hasResepFields && effectiveInfoFarmasi.verifikasiResepAsli,
        konfirmasiUsia18Wajar: evaluasi.requiresPrekursorOotBtCheck &&
            effectiveInfoFarmasi.konfirmasiUsia18Wajar,
        konfirmasiEdukasiOwa:
            evaluasi.requiresOwaCheck && effectiveInfoFarmasi.konfirmasiEdukasiOwa,
        konfirmasiCekLasa:
            evaluasi.hasLasa && effectiveInfoFarmasi.konfirmasiCekLasa,
        peringatanRantaiDinginTampil: evaluasi.hasColdChain,
        catatanPenyerahan: effectiveInfoFarmasi.catatanPenyerahan,
        itemJumlahSesuaiResep:
            hasResepFields && effectiveInfoFarmasi.itemJumlahSesuaiResep,
        createdAt: nowIso,
      );
      await txn.insert('transaksi_info_farmasi', infoRow.toDbMap());

      final itemDetails = <TransaksiItemDetail>[];
      final createdMutasiMaps = <Map<String, Object?>>[];
      final touchedBatches = <String, Map<String, Object?>>{};
      String? lastHlc;

      for (var i = 0; i < verifiedItems.length; i++) {
        final req = verifiedItems[i];
        final obat = req.obat;
        final satuan = req.satuan;
        final qtyDasar = konversiKeSatuanDasar(
          qtyInput: req.qtyInput,
          faktorKeDasar: satuan.faktorKeDasar,
        );
        final subtotalItem = subtotalItems[i];
        final itemId = _uuid.v4();

        final trxItem = TransaksiItem(
          id: itemId,
          transaksiId: transaksiId,
          obatId: obat.id,
          satuanId: satuan.id,
          namaObatSnapshot: obat.namaObat,
          bentukSediaanSnapshot: obat.bentukSediaan,
          kekuatanSnapshot: obat.kekuatan,
          golonganObatSnapshot: obat.golonganObat,
          jenisSpSnapshot: obat.jenisSp,
          isOwaSnapshot: obat.isOwa,
          isLasaSnapshot: obat.isLasa,
          kondisiSuhuSnapshot: obat.kondisiSuhu,
          satuanNamaSnapshot: satuan.namaSatuan,
          faktorKonversi: satuan.faktorKeDasar,
          qtyInput: req.qtyInput,
          qtyDasar: qtyDasar,
          hargaSatuan: satuan.hargaJual,
          diskonItem: req.diskonItem,
          subtotalItem: subtotalItem,
          urutanBaris: i + 1,
        );
        await txn.insert('transaksi_item', trxItem.toDbMap(includeV5: hasV5));

        final batchLinks = <TransaksiItemBatch>[];
        var sisa = qtyDasar;
        for (final m in bahanPerBaris[i] ?? const <MutasiStok>[]) {
          sisa -= m.qtyKeluar;
          final link = TransaksiItemBatch(
            id: _uuid.v4(),
            transaksiItemId: itemId,
            batchId: m.batchId,
            setoranSatuanDasar: batchesByObat[obat.id]!
                .firstWhere((b) => b.batch.id == m.batchId).batch.setoranSatuanDasar,
            mutasiStokId: m.id,
            nomorBatchSnapshot: m.nomorBatchSnapshot,
            tanggalEdSnapshot: m.tanggalEdSnapshot,
            qtyDasar: m.qtyKeluar,
            urutanBaris: batchLinks.length + 1,
          );
          await txn.insert('transaksi_item_batch', link.toDbMap(includeV5: hasV5));
          batchLinks.add(link);
        }
        if (sisa < 0) {
          throw const DomainValidationException('Jumlah baris lebih kecil dari bahan racikan.');
        }
        if (sisa > 0) {
          final currentBatches = batchesByObat[obat.id]!;
          final preview = previewFefoAllocation(
            batches: currentBatches,
            qtyDasarDiminta: sisa,
            hariIni: now,
          );
          if (!preview.cukup) {
            throw InsufficientStockException(
              'Alokasi FEFO "${obat.namaObat}" tidak mencukupi.',
            );
          }

          // Perbarui saldo batch in-memory agar baris keranjang berikutnya dari obat sama lanjut ke sisa batch yang benar.
          final sisaByBatchId = <String, int>{
            for (final alloc in preview.items)
              alloc.batchSummary.batch.id: alloc.saldoSesudah,
          };
          batchesByObat[obat.id] = currentBatches.map((summary) {
            final updatedSaldo = sisaByBatchId[summary.batch.id];
            if (updatedSaldo == null) return summary;
            return BatchStokSummary(
              batch: summary.batch,
              saldoAktif: updatedSaldo,
              saldoKarantina: summary.saldoKarantina,
              sisaHari: summary.sisaHari,
              statusEd: summary.statusEd,
              ditahanRekonsiliasi: summary.ditahanRekonsiliasi,
            );
          }).toList();

          // Bug v0.6.3 #2: harga satuan dasar floor (subtotal ~/ qty) membuat
          // total nilai mutasi item kurang sampai qtyDasar-1 rupiah. Harga dasar
          // tetap floor untuk semua baris batch, dan sisa pembulatan nilai jual
          // ditaruh di baris batch terakhir agar total nilai mutasi item
          // menyamai subtotalItem (kecuali sisa tak habis dibagi qty baris
          // terakhir, loss maksimal qty baris terakhir - 1).
          final hargaDasarEff = subtotalItem ~/ qtyDasar;
          final sisaNilaiJual = subtotalItem - hargaDasarEff * qtyDasar;

          for (var bIdx = 0; bIdx < preview.items.length; bIdx++) {
            final alloc = preview.items[bIdx];
            final take = alloc.qtyDasarDiambil;
            final isBarisTerakhir = bIdx == preview.items.length - 1;
            final hargaBaris = isBarisTerakhir
                ? hargaDasarEff + sisaNilaiJual ~/ take
                : hargaDasarEff;
            final nextObatSaldo = runningObatSaldo[obat.id]! - take;
            if (alloc.saldoSesudah < 0) {
              throw const InsufficientStockException(
                'Stok tidak mencukupi dan ditolak agar tidak negatif.',
              );
            }
            runningObatSaldo[obat.id] = nextObatSaldo;

            final exactPack = take % satuan.faktorKeDasar == 0;
            final rowSatuanInput =
                exactPack ? satuan.namaSatuan : obat.satuanDasar;
            final rowQtyInput = exactPack ? take ~/ satuan.faktorKeDasar : take;
            final rowFaktor = exactPack ? satuan.faktorKeDasar : 1;

            final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;
            if (hlcAlloc != null) lastHlc = hlcAlloc.hlc;

            final mutasiId = _uuid.v4();
            final mutasi = MutasiStok(
              id: mutasiId,
              waktuMutasi: waktuStr,
              obatId: obat.id,
              batchId: alloc.batchSummary.batch.id,
              nomorBatchSnapshot: alloc.batchSummary.batch.nomorBatch,
              tanggalEdSnapshot: alloc.batchSummary.batch.tanggalEd,
              jenisMutasi: JenisMutasi.penjualanDispensing,
              qtyMasuk: 0,
              qtyKeluar: take,
              efekStokAktif: -take,
              efekStokKarantina: 0,
              satuanInput: rowSatuanInput,
              qtyInput: rowQtyInput,
              faktorKonversiInput: rowFaktor,
              hargaSatuanDasar: hargaBaris,
              saldoAkhirBatch: alloc.saldoSesudah < 0 ? 0 : alloc.saldoSesudah,
              saldoAkhirObat: nextObatSaldo < 0 ? 0 : nextObatSaldo,
              jenisRef: 'transaksi',
              noDokumenRef: nomorNota,
              sumberAtauTujuan: effectiveInfoFarmasi.namaPasien,
              petugas: kasirFinal,
              catatan: 'Penjualan kasir $nomorNota',
              sourceDeviceId: hlcAlloc?.deviceId,
              hlcTimestamp: hlcAlloc?.hlc,
            );
            final mutasiMap = await insertMutasiStok(
              txn,
              mutasi,
              includeV5: hasV5,
            );
            createdMutasiMaps.add(mutasiMap);
            touchedBatches[alloc.batchSummary.batch.id] =
                alloc.batchSummary.batch.toDbMap();

            final batchLink = TransaksiItemBatch(
              id: _uuid.v4(),
              transaksiItemId: itemId,
              batchId: alloc.batchSummary.batch.id,
              mutasiStokId: mutasiId,
              nomorBatchSnapshot: alloc.batchSummary.batch.nomorBatch,
              tanggalEdSnapshot: alloc.batchSummary.batch.tanggalEd,
              qtyDasar: take,
              setoranSatuanDasar: alloc.batchSummary.batch.setoranSatuanDasar,
              urutanBaris: batchLinks.length + 1,
            );
            await txn.insert(
              'transaksi_item_batch',
              batchLink.toDbMap(includeV5: hasV5),
            );
            batchLinks.add(batchLink);
          }

        }

        itemDetails.add(
          TransaksiItemDetail(
            item: trxItem,
            isRacikan: bahanPerBaris.containsKey(i),
            batches: batchLinks,
            qtyDireturPerBatch: const <String, int>{},
          ),
        );
      }

      if (linkedResep != null && hasV7) {
        await txn.update(
          'resep',
          <String, Object?>{
            'status': StatusResep.diserahkan.dbValue,
            'updated_at': nowIso,
          },
          where: 'id = ?',
          whereArgs: <Object?>[linkedResep.id],
        );
        await txn.rawUpdate(
          'UPDATE resep_item SET qty_diserahkan_dasar = qty_dasar WHERE resep_id = ?',
          <Object?>[linkedResep.id],
        );
        await insertAuditApotekInTxn(
          txn,
          now: now,
          aksi: 'penyerahan_resep',
          entitas: 'resep',
          entitasId: linkedResep.id,
          aktor: petugas,
          detail: <String, Object?>{
            'nomor_resep': linkedResep.nomorResep,
            'apoteker_skrining_id': linkedResep.apotekerSkriningId,
            'jumlah_dasar': await txn.query('resep_item', columns: ['id', 'qty_diserahkan_dasar'],
                where: 'resep_id = ?', whereArgs: [linkedResep.id]),
            'nomor_nota': nomorNota,
            'transaksi_id': transaksiId,
          },
          uuid: _uuid,
        );
        if (hasV5) {
          final updatedResep = (await txn.query(
            'resep',
            where: 'id = ?',
            whereArgs: <Object?>[linkedResep.id],
            limit: 1,
          ))
              .single;
          final rItems = await txn.query(
            'resep_item',
            where: 'resep_id = ?',
            whereArgs: <Object?>[linkedResep.id],
            orderBy: 'urutan_baris ASC',
          );
          final rKom = await txn.query(
            'resep_komunikasi',
            where: 'resep_id = ?',
            whereArgs: <Object?>[linkedResep.id],
          );
          await enqueueOutboxEvent(
            txn,
            aggregateType: 'resep',
            aggregateId: linkedResep.id,
            eventType: 'resep_synced',
            payload: <String, Object?>{
              'resep': Map<String, Object?>.from(updatedResep),
              'items': rItems.map(Map<String, Object?>.from).toList(),
              'komunikasi_list': rKom.map(Map<String, Object?>.from).toList(),
            },
            now: now,
            uuid: _uuid,
          );
        }
      }

      // Mesin posting Fase 5: jurnal pendapatan dan HPP dalam transaksi yang
      // sama dengan penjualan, sehingga tidak ada jurnal tanpa dokumen penuh.
      // Database legacy pra-v9 belum punya tabel jurnal: dilewati saja.
      final hasV9 = await hasV9AkuntansiSchema(txn);
      if (hasV9) {
      final tanggalJurnal = waktuStr.substring(0, 10);
      final isTempo = metodeBayar == MetodeBayar.tempo;
      final akunTerima = metodeBayar == MetodeBayar.transfer ||
              metodeBayar == MetodeBayar.qris
          ? AkunKode.bank
          : AkunKode.kas;
      final barisPenjualan = <JurnalBarisInput>[
        if (isTempo)
          JurnalBarisInput(
            kodeAkun: AkunKode.piutang,
            debit: paymentSummary.totalBayar,
            memo: 'Piutang $nomorNota',
          )
        else
          JurnalBarisInput(
            kodeAkun: akunTerima,
            debit: paymentSummary.totalBayar,
            memo: 'Penerimaan $nomorNota',
          ),
        if (paymentSummary.diskonNota > 0)
          JurnalBarisInput(
            kodeAkun: AkunKode.diskonPenjualan,
            debit: paymentSummary.diskonNota,
            memo: 'Diskon nota $nomorNota',
          ),
        JurnalBarisInput(
          kodeAkun: AkunKode.penjualanObat,
          // Bug v0.6.3 #6: PPN dihitung dari DPP (subtotal - diskon nota),
          // bukan subtotal. Penjualan tetap subtotal - PPN agar jurnal
          // seimbang; koreksi PPN menaikkan net penjualan, bukan mengubah
          // total kas/piutang.
          kredit: pengaturan.modePkp
              ? (pkpPajakTermasukSubtotal
                    ? paymentSummary.subtotal - pajakKeluaranFinal
                    : paymentSummary.subtotal)
              : paymentSummary.subtotal + paymentSummary.pajakNominal,
          memo: 'Penjualan $nomorNota',
        ),
        if (paymentSummary.tuslahEmbalase > 0)
          JurnalBarisInput(
            kodeAkun: AkunKode.tuslahEmbalase,
            kredit: paymentSummary.tuslahEmbalase,
            memo: 'Tuslah $nomorNota',
          ),
        if (pengaturan.modePkp && pajakKeluaranFinal > 0)
          JurnalBarisInput(
            kodeAkun: AkunKode.ppnKeluaran,
            kredit: pajakKeluaranFinal,
            memo: 'PPN Keluaran $nomorNota',
          ),
        if (paymentSummary.pembulatanNominal > 0)
          JurnalBarisInput(
            kodeAkun: AkunKode.pembulatanPenjualan,
            kredit: paymentSummary.pembulatanNominal,
            memo: 'Pembulatan $nomorNota',
          )
        else if (paymentSummary.pembulatanNominal < 0)
          JurnalBarisInput(
            kodeAkun: AkunKode.pembulatanPenjualan,
            debit: -paymentSummary.pembulatanNominal,
            memo: 'Pembulatan $nomorNota',
          ),
      ];
      await _jurnalRepository.postInTxn(
        txn,
        tipeSumber: 'penjualan',
        sumberId: transaksiId,
        peran: 'pendapatan',
        tanggal: tanggalJurnal,
        tanggalKas: isTempo ? null : tanggalJurnal,
        baris: barisPenjualan,
        keterangan: 'Penjualan kasir $nomorNota',
        dibuatOleh: petugas?.id,
        now: now,
      );

      final totalHpp = await _hitungHppPenjualanInTxn(
        txn,
        itemDetails: itemDetails,
        modePkp: pengaturan.modePkp,
      );
      final nilaiTitipan = itemDetails
          .expand((item) => item.batches)
          .fold(0, (total, batch) =>
              total + batch.qtyDasar * (batch.setoranSatuanDasar ?? 0));
      if (nilaiTitipan > 0) {
        await _jurnalRepository.postInTxn(
          txn, tipeSumber: 'konsinyasi_terjual', sumberId: transaksiId,
          peran: 'titipan', tanggal: tanggalJurnal, noBukti: nomorNota,
          dibuatOleh: petugas?.id, now: now,
          baris: [
            JurnalBarisInput(kodeAkun: AkunKode.hppPenjualan, debit: nilaiTitipan),
            JurnalBarisInput(kodeAkun: AkunKode.utangKonsinyasi, kredit: nilaiTitipan),
          ],
        );
      }
      if (totalHpp > 0) {
        await _jurnalRepository.postInTxn(
          txn,
          tipeSumber: 'hpp_penjualan',
          sumberId: transaksiId,
          peran: 'hpp',
          tanggal: tanggalJurnal,
          baris: <JurnalBarisInput>[
            JurnalBarisInput(
              kodeAkun: AkunKode.hppPenjualan,
              debit: totalHpp,
              memo: 'HPP $nomorNota',
            ),
            JurnalBarisInput(
              kodeAkun: AkunKode.persediaan,
              kredit: totalHpp,
              memo: 'Persediaan keluar $nomorNota',
            ),
          ],
          keterangan: 'HPP penjualan $nomorNota',
          dibuatOleh: petugas?.id,
          now: now,
        );
      }
      }

      if (hasV5) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'transaksi',
          aggregateId: transaksiId,
          eventType: 'transaksi_created',
          hlcOverride: lastHlc,
          payload: <String, Object?>{
            'transaksi': transaksi.toDbMap(includeV5: true, includeV7: hasV7),
            'info_farmasi': infoRow.toDbMap(),
            'items': itemDetails
                .map((d) => d.item.toDbMap(includeV5: true))
                .toList(),
            'item_batches': <Map<String, Object?>>[
              for (final d in itemDetails)
                for (final b in d.batches) b.toDbMap(includeV5: true),
            ],
            'batches': touchedBatches.values.toList(),
            'mutasi_list': createdMutasiMaps,
          },
          now: now,
          uuid: _uuid,
        );
      }

      if (penyerahan != null) {
        await swamedikasi.rekamPenyerahan(txn, penyerahan, transaksiId, now);
      }
      if (linkedResep != null) {
        _appDb.gunakanHakSerah(linkedResep.id);
        hakDipakai = true;
      }
      final detail = TransaksiDetail(
        transaksi: transaksi,
        infoFarmasi: infoRow,
        items: itemDetails,
        returList: const <ReturPenjualanDetail>[],
      );
      return detail;
        });
        // COMMIT sudah sukses saat blok transaction selesai; baru picu sync.
        unawaited(
          Future<void>.sync(() => onPenjualanTersimpan?.call()),
        );
        return detail;
      } on DatabaseException catch (e) {
        if (hakDipakai) {
          // SQLite dapat membiarkan transaksi terbuka setelah COMMIT ditolak.
          try {
            await _db.execute('ROLLBACK');
          } on DatabaseException catch (rollback) {
            if (!rollback.toString().toLowerCase().contains('no transaction is active')) rethrow;
          }
          rethrow;
        }
        final message = e.toString().toLowerCase();
        final isNotaUnique = message.contains('unique constraint failed') &&
            message.contains('transaksi.nomor_nota');
        final isBusyLock = message.contains('database is locked') ||
            message.contains('sqlite_busy');
        if ((!isNotaUnique && !isBusyLock) || attempt == 3) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 20 * (attempt + 1)));
      }
    }
    throw StateError('Retry nomor nota tidak menghasilkan transaksi.');
  }

  /// Total HPP penjualan sesuai kebijakan PPN: PKP memakai biaya eksklusi
  /// PPN (`hpp_tanpa_ppn`), non-PKP memakai biaya termasuk PPN
  /// (`hpp_satuan_dasar`). Batch tanpa biaya dihitung 0 dan dilaporkan
  /// sebagai "HPP belum tersedia" di luar mesin posting ini.
  Future<int> _hitungHppPenjualanInTxn(
    DatabaseExecutor txn, {
    required List<TransaksiItemDetail> itemDetails,
    required bool modePkp,
  }) async {
    final batchIds = <String>{
      for (final d in itemDetails)
        for (final b in d.batches) b.batchId,
    };
    if (batchIds.isEmpty) return 0;
    final idList = batchIds.toList();
    final placeholders = List.filled(idList.length, '?').join(', ');
    final rows = await txn.rawQuery(
      'SELECT id, hpp_tanpa_ppn, harga_beli_satuan_dasar '
      'FROM batch_obat WHERE id IN ($placeholders)',
      idList,
    );
    int biayaSatuan(Map<String, Object?> row) {
      final hppTanpaPpn = (row['hpp_tanpa_ppn'] as int?) ?? 0;
      final hargaBeli = (row['harga_beli_satuan_dasar'] as int?) ?? 0;
      if (modePkp) return hppTanpaPpn > 0 ? hppTanpaPpn : hargaBeli;
      return hargaBeli;
    }

    final costById = <String, int>{
      for (final row in rows) row['id'] as String: biayaSatuan(row),
    };
    var total = 0;
    for (final d in itemDetails) {
      for (final b in d.batches) {
        total += b.qtyDasar * (costById[b.batchId] ?? 0);
      }
    }
    return total;
  }

  /// Total biaya batch yang diretur pelanggan (basis sama dengan HPP
  /// penjualan): PKP memakai hpp_tanpa_ppn, non-PKP harga beli satuan dasar.
  Future<int> _hitungHppReturInTxn(
    DatabaseExecutor txn, {
    required List<_PendingReturLine> pendingRows,
    required bool modePkp,
  }) async {
    if (pendingRows.isEmpty) return 0;
    final batchIds = <String>{for (final l in pendingRows) l.batch.id};
    final idList = batchIds.toList();
    final placeholders = List.filled(idList.length, '?').join(', ');
    final rows = await txn.rawQuery(
      'SELECT id, hpp_tanpa_ppn, harga_beli_satuan_dasar '
      'FROM batch_obat WHERE id IN ($placeholders)',
      idList,
    );
    int biayaSatuan(Map<String, Object?> row) {
      final hppTanpaPpn = (row['hpp_tanpa_ppn'] as int?) ?? 0;
      final hargaBeli = (row['harga_beli_satuan_dasar'] as int?) ?? 0;
      if (modePkp) return hppTanpaPpn > 0 ? hppTanpaPpn : hargaBeli;
      return hargaBeli;
    }

    final costById = <String, int>{
      for (final row in rows) row['id'] as String: biayaSatuan(row),
    };
    var total = 0;
    for (final l in pendingRows) {
      total += l.qtyDasar * (costById[l.batch.id] ?? 0);
    }
    return total;
  }

  Future<TransaksiDetail> batalkanTransaksi({
    required String transaksiId,
    required String alasanBatal,
    required bool konfirmasiFisikBelumKeluar,
    String petugas = 'Owner',
    String? aktorId,
    DateTime? waktuBatalOverride,
    TujuanRefundVoid tujuanRefund = TujuanRefundVoid.kas,
  }) async {
    final cleanAlasan = alasanBatal.trim();
    if (cleanAlasan.isEmpty) {
      throw const DomainValidationException('Alasan pembatalan (void) wajib diisi.');
    }
    if (!konfirmasiFisikBelumKeluar) {
      throw const DomainValidationException(
        'Centang konfirmasi "Pastikan fisik obat belum keluar dari apotek" sebelum void.',
      );
    }

    final now = waktuBatalOverride ?? _clock();
    final waktuStr = formatWaktuMutasi(now);
    final petugasFinal = petugas.trim().isEmpty ? 'Owner' : petugas.trim();

    await _db.transaction((txn) async {
      final detail = await _getTransaksiDetailInExecutor(txn, transaksiId);
      if (detail == null) {
        throw const DomainValidationException('Transaksi tidak ditemukan.');
      }
      await _cekPembalikanRacikan(txn, detail);
      if (detail.transaksi.statusTransaksi != StatusTransaksi.selesai) {
        throw DomainValidationException(
          'Hanya transaksi berstatus Selesai yang dapat di-void (status saat ini: ${detail.transaksi.statusTransaksi.label}).',
        );
      }
      if (detail.hasRetur) {
        throw const DomainValidationException(
          'Transaksi yang sudah memiliki retur tidak dapat di-void.',
        );
      }

      // Void Tempo: dibolehkan walau sudah ada pembayaran piutang (brief
      // 4.8). Piutang hanya dikredit sebesar sisa saat void; selisihnya
      // (sudah dibayar) dikembalikan ke tujuan pilihan owner di layar void.
      Piutang? piutangAktif;
      var sudahDibayarPiutang = 0;
      if (await hasV7Fase4Schema(txn)) {
        // Sertakan piutang lunas: pembayaran penuh mengubah status ke
        // 'lunas', tetapi void tetap wajib mengembalikan seluruh nilai
        // (sisa 0) ke akun refund pilihan owner, bukan mengkredit ulang
        // Piutang penuh (brief 4.8).
        final piutangRows = await txn.query(
          'piutang',
          where: 'transaksi_id = ? AND status IN (?, ?)',
          whereArgs: <Object?>[
            transaksiId,
            StatusPiutang.aktif.dbValue,
            StatusPiutang.lunas.dbValue,
          ],
          limit: 1,
        );
        if (piutangRows.isNotEmpty) {
          final piutang = Piutang.fromDbMap(piutangRows.first);
          final paidRows = await txn.rawQuery(
            'SELECT COALESCE(SUM(nominal), 0) AS s FROM piutang_pembayaran WHERE piutang_id = ?',
            <Object?>[piutang.id],
          );
          sudahDibayarPiutang = (paidRows.first['s'] as int?) ?? 0;
          piutangAktif = piutang;
        }
      }

      final hasTerkendali = detail.items.any(
        (d) => isObatTerkendali(
          golonganObat: d.item.golonganObatSnapshot,
          jenisSp: d.item.jenisSpSnapshot,
        ),
      );
      final rbacActive = await hasActivePenggunaInExecutor(txn);
      Pengguna? aktor;
      if (aktorId != null && aktorId.trim().isNotEmpty) {
        aktor = await loadPenggunaInExecutor(txn, aktorId);
        if (aktor == null) {
          throw const AuthorizationException('Petugas otorisasi void tidak ditemukan.');
        }
      }
      if (hasTerkendali && (aktor != null || rbacActive)) {
        if (aktor == null) {
          throw const AuthorizationException(
            'Void transaksi obat terkendali wajib diotorisasi oleh APJ (Apoteker Penanggung Jawab).',
          );
        }
        RbacEvaluator.assertAllowed(
          aktor: aktor,
          aksi: AksiRbac.finalisasiSelisihAtauVoidTerkendali,
          now: now,
        );
      }
      if (aktor != null) {
        await insertAuditApotekInTxn(
          txn,
          now: now,
          aksi: hasTerkendali ? 'void_transaksi_terkendali' : 'void_transaksi',
          entitas: 'transaksi',
          entitasId: transaksiId,
          aktor: aktor,
          detail: <String, Object?>{
            'nomor_nota': detail.transaksi.nomorNota,
            'alasan': cleanAlasan,
            if (piutangAktif != null && sudahDibayarPiutang > 0) ...<String, Object?>{
              'sudah_dibayar_piutang': sudahDibayarPiutang,
              'tujuan_refund': tujuanRefund.dbValue,
            },
          },
          uuid: _uuid,
        );
      }

      final hasV5 = await hasV5SyncSchema(txn);
      final voidMutasiMaps = <Map<String, Object?>>[];
      String? lastHlc;

      for (final itemDetail in detail.items) {
        final item = itemDetail.item;
        final obatRows = await txn.query(
          'obat',
          columns: <String>['satuan_dasar'],
          where: 'id = ?',
          whereArgs: <Object?>[item.obatId],
          limit: 1,
        );
        final satuanDasarObat = obatRows.isNotEmpty
            ? (obatRows.first['satuan_dasar'] as String)
            : item.satuanNamaSnapshot;

        // Bug v0.6.3 #2: sama dengan penjualan, sisa pembulatan nilai jual
        // item ditaruh di baris batch terakhir agar total nilai mutasi void
        // menyamai subtotalItem item asal.
        final hargaDasarVoid = item.subtotalItem ~/ item.qtyDasar;
        final sisaNilaiVoid = item.subtotalItem - hargaDasarVoid * item.qtyDasar;
        for (var bIdx = 0; bIdx < itemDetail.batches.length; bIdx++) {
          final batchAlloc = itemDetail.batches[bIdx];
          final batchRows = await txn.query(
            'batch_obat',
            where: 'id = ?',
            whereArgs: <Object?>[batchAlloc.batchId],
            limit: 1,
          );
          if (batchRows.isEmpty) {
            throw const DomainValidationException('Batch asal transaksi tidak ditemukan.');
          }
          final batch = BatchObat.fromDbMap(batchRows.first);
          if (batch.statusBatch != StatusBatch.aktif) {
            throw BatchStatusException(
              'Batch ${batch.nomorBatch} berstatus ${batch.statusBatch.label} sehingga tidak dapat di-void kembali ke stok aktif.',
            );
          }

          final saldoBatchSebelum =
              await _getSaldoAktifBatch(txn, batch.id);
          final saldoObatSebelum =
              await _getSaldoAktifObat(txn, item.obatId);
          final take = batchAlloc.qtyDasar;

          final exactPack = take % item.faktorKonversi == 0;
          final mutasiSatuan =
              exactPack ? item.satuanNamaSnapshot : satuanDasarObat;
          final mutasiQtyInput =
              exactPack ? take ~/ item.faktorKonversi : take;
          final mutasiFaktor = exactPack ? item.faktorKonversi : 1;

          final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;
          if (hlcAlloc != null) lastHlc = hlcAlloc.hlc;

          final mutasi = MutasiStok(
            id: _uuid.v4(),
            waktuMutasi: waktuStr,
            obatId: item.obatId,
            batchId: batch.id,
            nomorBatchSnapshot: batch.nomorBatch,
            tanggalEdSnapshot: batch.tanggalEd,
            jenisMutasi: JenisMutasi.batalTransaksiMasuk,
            qtyMasuk: take,
            qtyKeluar: 0,
            efekStokAktif: take,
            efekStokKarantina: 0,
            satuanInput: mutasiSatuan,
            qtyInput: mutasiQtyInput,
            faktorKonversiInput: mutasiFaktor,
            hargaSatuanDasar: bIdx == itemDetail.batches.length - 1
                ? hargaDasarVoid + sisaNilaiVoid ~/ batchAlloc.qtyDasar
                : hargaDasarVoid,
            saldoAkhirBatch: (saldoBatchSebelum + take) < 0 ? 0 : (saldoBatchSebelum + take),
            saldoAkhirObat: (saldoObatSebelum + take) < 0 ? 0 : (saldoObatSebelum + take),
            jenisRef: 'void_transaksi',
            noDokumenRef: detail.transaksi.nomorNota,
            sumberAtauTujuan: detail.infoFarmasi.namaPasien,
            petugas: petugasFinal,
            catatan: 'Void ${detail.transaksi.nomorNota}: $cleanAlasan',
            sourceDeviceId: hlcAlloc?.deviceId,
            hlcTimestamp: hlcAlloc?.hlc,
          );
          final mutasiMap = await insertMutasiStok(
            txn,
            mutasi,
            includeV5: hasV5,
          );
          voidMutasiMaps.add(mutasiMap);
        }
      }

      await txn.update(
        'transaksi',
        <String, Object?>{
          'status_transaksi': StatusTransaksi.dibatalkan.dbValue,
          'status_bayar': StatusBayar.voided.dbValue,
          'sisa_piutang': 0,
          'dibatalkan_pada': waktuStr,
          'alasan_batal': cleanAlasan,
          'dibatalkan_oleh': petugasFinal,
        },
        where: 'id = ?',
        whereArgs: <Object?>[transaksiId],
      );
      if (piutangAktif != null) {
        await txn.update(
          'piutang',
          <String, Object?>{
            'status': StatusPiutang.dibatalkan.dbValue,
            'voided_at': waktuStr,
            'sisa_piutang': 0,
            'updated_at': now.toUtc().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: <Object?>[piutangAktif.id],
        );
      }

      // Mesin posting Fase 5: void membalik jurnal pendapatan dan HPP
      // penjualan asal (brief Bagian 4.6); bila ada pembayaran piutang,
      // Piutang hanya dikredit sebesar sisa dan sisanya jadi refund
      // (brief 4.8). Legacy pra-v9: lewati.
      if (await hasV9AkuntansiSchema(txn)) {
        final tanggalVoid = waktuStr.substring(0, 10);
        if (piutangAktif != null && sudahDibayarPiutang > 0) {
          // Brief 4.8: piutang hanya dikredit sebesar sisa saat void;
          // selisihnya (sudah dibayar) dikredit ke tujuan pilihan owner.
          final kodeAkunRefund = switch (tujuanRefund) {
            TujuanRefundVoid.kas => AkunKode.kas,
            TujuanRefundVoid.bank => AkunKode.bank,
            TujuanRefundVoid.saldoPelanggan => AkunKode.saldoPelanggan,
          };
          await _jurnalRepository.postVoidPendapatanSetelahBayarInTxn(
            txn,
            sumberId: transaksiId,
            tanggal: tanggalVoid,
            sisaPiutang: piutangAktif.sisaPiutang,
            kodeAkunRefund: kodeAkunRefund,
            keterangan:
                'Void penjualan ${detail.transaksi.nomorNota}: $cleanAlasan',
            dibuatOleh: aktorId,
            now: now,
          );
        } else {
          await _jurnalRepository.postReversalInTxn(
            txn,
            tipeSumberSumber: 'penjualan',
            sumberId: transaksiId,
            peranSumber: 'pendapatan',
            tipeSumberBalik: 'void_penjualan',
            sumberIdBalik: transaksiId,
            peranBalik: 'pendapatan',
            tanggal: tanggalVoid,
            keterangan:
                'Void penjualan ${detail.transaksi.nomorNota}: $cleanAlasan',
            dibuatOleh: aktorId,
            now: now,
          );
        }
        await _jurnalRepository.postReversalInTxn(
          txn,
          tipeSumberSumber: 'hpp_penjualan',
          sumberId: transaksiId,
          peranSumber: 'hpp',
          tipeSumberBalik: 'void_hpp',
          sumberIdBalik: transaksiId,
          peranBalik: 'hpp',
          tanggal: tanggalVoid,
          keterangan: 'Void HPP ${detail.transaksi.nomorNota}',
          dibuatOleh: aktorId,
          now: now,
        );
        await _jurnalRepository.postReversalInTxn(
          txn, tipeSumberSumber: 'konsinyasi_terjual', sumberId: transaksiId,
          peranSumber: 'titipan', tipeSumberBalik: 'konsinyasi_balik',
          sumberIdBalik: transaksiId, peranBalik: 'titipan', tanggal: tanggalVoid,
          keterangan: 'Void titipan ${detail.transaksi.nomorNota}',
          dibuatOleh: aktorId, now: now,
          tautkanJurnalAsal: true,
        );
      }

      if (hasV5) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'transaksi',
          aggregateId: transaksiId,
          eventType: 'transaksi_voided',
          hlcOverride: lastHlc,
          payload: <String, Object?>{
            'transaksi_id': transaksiId,
            'status_transaksi': StatusTransaksi.dibatalkan.dbValue,
            'status_bayar': StatusBayar.voided.dbValue,
            'sisa_piutang': 0,
            'dibatalkan_pada': waktuStr,
            'alasan_batal': cleanAlasan,
            'dibatalkan_oleh': petugasFinal,
            'mutasi_list': voidMutasiMaps,
            if (piutangAktif != null)
              'piutang_void': <String, Object?>{
                'id': piutangAktif.id,
                'voided_at': waktuStr,
                'sisa_piutang_dikredit': piutangAktif.sisaPiutang,
                if (sudahDibayarPiutang > 0) ...<String, Object?>{
                  'sudah_dibayar': sudahDibayarPiutang,
                  'tujuan_refund': tujuanRefund.dbValue,
                },
              },
          },
          now: now,
          uuid: _uuid,
        );
      }
    });

    return (await getTransaksiDetail(transaksiId))!;
  }

  Future<TransaksiDetail> catatReturPenjualan({
    required String transaksiId,
    required List<ReturItemRequest> items,
    required String alasanRetur,
    MetodeBayar? metodeRefund,
    String petugas = 'Owner',
    String? catatan,
    DateTime? waktuReturOverride,
  }) async {
    final cleanAlasan = alasanRetur.trim();
    if (cleanAlasan.isEmpty) {
      throw const DomainValidationException('Alasan retur pelanggan wajib diisi.');
    }
    if (items.isEmpty) {
      throw const DomainValidationException(
        'Pilih minimal satu item/batch untuk diretur.',
      );
    }

    // Agregasikan permintaan retur per (transaksiItemId, batchId) untuk cegah bypass over-retur lewat baris ganda.
    final aggregatedQty = <(String, String), int>{};
    for (final req in items) {
      if (req.qtyDasar <= 0) {
        throw const DomainValidationException(
          'Jumlah retur per item/batch harus lebih dari 0.',
        );
      }
      final key = (req.transaksiItemId, req.batchId);
      aggregatedQty[key] = (aggregatedQty[key] ?? 0) + req.qtyDasar;
    }

    final now = waktuReturOverride ?? _clock();
    final waktuStr = formatWaktuMutasi(now);
    final nowIso = now.toIso8601String();
    final petugasFinal = petugas.trim().isEmpty ? 'Owner' : petugas.trim();

    await _db.transaction((txn) async {
      final detail = await _getTransaksiDetailInExecutor(txn, transaksiId);
      if (detail == null) {
        throw const DomainValidationException('Transaksi tidak ditemukan.');
      }
      final status = detail.transaksi.statusTransaksi;
      if (status != StatusTransaksi.selesai &&
          status != StatusTransaksi.returSebagian) {
        throw DomainValidationException(
          'Transaksi berstatus ${status.label} tidak dapat menerima retur pelanggan.',
        );
      }

      final itemDetailById = <String, TransaksiItemDetail>{
        for (final d in detail.items) d.item.id: d,
      };
      final batchById = <String, BatchObat>{};

      for (final entry in aggregatedQty.entries) {
        final itemId = entry.key.$1;
        final batchId = entry.key.$2;
        final reqQty = entry.value;

        final itemDetail = itemDetailById[itemId];
        if (itemDetail == null) {
          throw const DomainValidationException(
            'Item transaksi untuk retur tidak ditemukan pada nota ini.',
          );
        }
        final pilihan = itemDetail.batches.where((b) => b.batchId == batchId);
        if (pilihan.isEmpty) {
          throw const DomainValidationException(
            'Batch yang dipilih tidak berasal dari item transaksi ini.',
          );
        }
        if (pilihan.length != 1 || itemDetail.isRacikan) {
          throw const DomainValidationException('Asal batch ambigu atau bahan racikan tidak dapat diretur.');
        }
        final batchAlloc = pilihan.single;
        if (detail.transaksi.resepId != null) {
          final asal = await txn.query('mutasi_stok',
              where: 'id = ? AND jenis_mutasi = ? AND obat_id = ? AND batch_id = ? AND qty_keluar = ? AND no_dokumen_ref = ?',
              whereArgs: [batchAlloc.mutasiStokId, JenisMutasi.penjualanDispensing.dbValue,
                  itemDetail.item.obatId, batchId, batchAlloc.qtyDasar, detail.transaksi.nomorNota]);
          if (asal.length != 1) {
            throw const DomainValidationException('Asal batch retur tidak cocok dengan nota.');
          }
        }
        final sisaBisaDiretur = itemDetail.sisaUntukBatch(batchAlloc);
        if (reqQty > sisaBisaDiretur) {
          throw DomainValidationException(
            'Jumlah retur "${itemDetail.item.namaObatSnapshot}" batch ${batchAlloc.nomorBatchSnapshot} ($reqQty) melebihi sisa terjual ($sisaBisaDiretur).',
          );
        }

        if (!batchById.containsKey(batchId)) {
          final batchRows = await txn.query(
            'batch_obat',
            where: 'id = ?',
            whereArgs: <Object?>[batchId],
            limit: 1,
          );
          if (batchRows.isEmpty) {
            throw const DomainValidationException(
              'Batch obat tidak ditemukan.',
            );
          }
          final batch = BatchObat.fromDbMap(batchRows.first);
          if (!batch.statusBatch.allowsCustomerReturnToKarantina) {
            throw BatchStatusException(
              'Lot ${batch.nomorBatch} sudah dimusnahkan penuh dan tidak dapat menerima retur karantina.',
            );
          }
          batchById[batchId] = batch;
        }
      }

      // Hitung alokasi neto + cap dua lapis sebelum menyisipkan header dan mutasi retur.
      final kalkulasi = hitungNilaiReturPenjualan(
        detail: detail,
        aggregatedQty: aggregatedQty,
      );
      final pendingRows = kalkulasi.baris
          .map(
            (row) => _PendingReturLine(
              itemDetail: row.itemDetail,
              batch: batchById[row.batchAlloc.batchId]!,
              qtyDasar: row.qtyDasar,
              nilaiReturItem: row.nilaiReturItem,
              setoranSatuanDasar: row.batchAlloc.setoranSatuanDasar ?? 0,
            ),
          )
          .toList();
      final totalNilaiRetur = kalkulasi.totalNilaiRetur;

      final hasV5 = await hasV5SyncSchema(txn);
      final hasV9 = await hasV9AkuntansiSchema(txn);
      final pengaturan = await _pengaturanRepository.getPengaturanInExecutor(txn);
      final syncState = hasV5 ? await getSyncStateInExecutor(txn) : null;
      final nomorRetur = await _generateNextDocNumber(
        txn,
        table: 'retur_penjualan',
        column: 'nomor_retur',
        prefix: 'RTR',
        date: now,
      );
      final returId = _uuid.v4();

      // Retur transaksi Tempo memotong piutang lebih dulu; hanya kelebihan
      // nilainya yang dibayarkan kembali sebagai uang (refund). Transaksi Tempo
      // yang piutangnya belum dibuat tetap memotong sisa_piutang transaksi,
      // supaya pelanggan yang belum membayar tidak menerima uang tunai.
      final isTempo = detail.transaksi.metodeBayar == MetodeBayar.tempo;
      Piutang? piutangAktif;
      var nilaiPotongPiutang = 0;
      int? sisaPiutangLama;
      if (isTempo && await hasV7Fase4Schema(txn)) {
        sisaPiutangLama = detail.transaksi.sisaPiutangEfektif;
        final piutangRows = await txn.query(
          'piutang',
          where: 'transaksi_id = ? AND status = ?',
          whereArgs: <Object?>[transaksiId, StatusPiutang.aktif.dbValue],
          limit: 1,
        );
        if (piutangRows.isNotEmpty) {
          piutangAktif = Piutang.fromDbMap(piutangRows.first);
          sisaPiutangLama = piutangAktif.sisaPiutang;
        }
        final sisaTersedia = sisaPiutangLama < 0 ? 0 : sisaPiutangLama;
        nilaiPotongPiutang = totalNilaiRetur < sisaTersedia
            ? totalNilaiRetur
            : sisaTersedia;
      }
      final nilaiRefund = totalNilaiRetur - nilaiPotongPiutang;
      MetodeBayar? effectiveMetodeRefund;
      if (nilaiRefund > 0) {
        final diminta = metodeRefund ??
            (detail.transaksi.metodeBayar == MetodeBayar.tempo
                ? null
                : detail.transaksi.metodeBayar);
        if (diminta == null || diminta == MetodeBayar.tempo) {
          throw const DomainValidationException(
            'Retur pada transaksi Tempo ini melebihi sisa piutang. Pilih metode pengembalian dana (Tunai/Transfer/QRIS) untuk kelebihan retur.',
          );
        }
        effectiveMetodeRefund = diminta;
      }

      // Pemisahan nilai retur per komponen nota (brief Bagian 4.5):
      // dpp + ppn + tuslah + pembulatan = total retur tepat, pembulatan
      // bertanda dipertahankan (kredit di jurnal bila negatif).
      // PPN kasir PKP bisa termasuk subtotal (kasir tidak mengisi pajak
      // eksplisit): ditandai total_bayar yang sama persis dengan nilai nota
      // tanpa pajak. Pajak eksplisit selalu menaikkan total_bayar sebesar
      // pajak, jadi keduanya bisa dibedakan deterministik.
      final pajakNotaTrx = detail.transaksi.pajakNominal;
      final nilaiNotaTanpaPajak =
          detail.transaksi.subtotal - detail.transaksi.diskonNota +
          detail.transaksi.tuslahEmbalase + detail.transaksi.pembulatanNominal;
      final pajakTermasukSubtotal =
          pajakNotaTrx > 0 && detail.transaksi.totalBayar == nilaiNotaTanpaPajak;
      final dppNotaKasir = pajakTermasukSubtotal
          ? detail.transaksi.subtotal -
                detail.transaksi.diskonNota -
                pajakNotaTrx
          : detail.transaksi.subtotal - detail.transaksi.diskonNota;
      final komponenRetur = hitungKomponenNilaiRetur(
        totalNilaiRetur: totalNilaiRetur,
        dppNota: dppNotaKasir < 0 ? 0 : dppNotaKasir,
        pajakNota: pajakNotaTrx,
        tuslahNota: detail.transaksi.tuslahEmbalase,
        pembulatanNota: detail.transaksi.pembulatanNominal,
      );
      final dppReturFinal = komponenRetur.dpp;
      final ppnRetur = komponenRetur.ppn;
      final tuslahRetur = komponenRetur.tuslah;
      final pembulatanRetur = komponenRetur.pembulatan;

      final versiRetur = effectiveMetodeRefund == MetodeBayar.tunai
          ? await AppDatabase.readSchemaVersion(txn)
          : 0;
      final shiftRefund = versiRetur >= 22
          ? await ShiftRepository.getShiftAktifInExecutor(txn)
          : null;
      final luarShift = versiRetur >= 26 && shiftRefund == null;
      final returHeader = ReturPenjualan(
        id: returId,
        nomorRetur: nomorRetur,
        transaksiId: transaksiId,
        waktuRetur: waktuStr,
        alasanRetur: cleanAlasan,
        totalNilaiRetur: totalNilaiRetur,
        nilaiPotongPiutang: nilaiPotongPiutang,
        metodeRefund: effectiveMetodeRefund,
        shiftRefundId: shiftRefund?.id,
        dppRetur: dppReturFinal,
        ppnRetur: ppnRetur,
        tuslahRetur: tuslahRetur,
        pembulatanRetur: pembulatanRetur,
        petugas: petugasFinal,
        catatan: catatan,
        sourceDeviceId: syncState?.deviceId,
        createdAt: nowIso,
      );
      await txn.insert(
        'retur_penjualan',
        returHeader.toDbMap(includeV5: hasV5, includeV9: hasV9),
      );
      if (luarShift) {
        await txn.insert('retur_tunai_luar_shift', {'retur_id': returId});
      }

      final returItemMaps = <Map<String, Object?>>[];
      final returMutasiMaps = <Map<String, Object?>>[];
      String? lastHlc;

      for (var rIdx = 0; rIdx < pendingRows.length; rIdx++) {
        final line = pendingRows[rIdx];
        final item = line.itemDetail.item;
        final obatRows = await txn.query(
          'obat',
          columns: <String>['satuan_dasar'],
          where: 'id = ?',
          whereArgs: <Object?>[item.obatId],
          limit: 1,
        );
        final satuanDasarObat = obatRows.isNotEmpty
            ? (obatRows.first['satuan_dasar'] as String)
            : item.satuanNamaSnapshot;

        final saldoAktifBatch =
            await _getSaldoAktifBatch(txn, line.batch.id);
        final saldoAktifObat = await _getSaldoAktifObat(txn, item.obatId);

        final hlcAlloc = hasV5 ? await allocateNextHlc(txn, now: now) : null;
        if (hlcAlloc != null) lastHlc = hlcAlloc.hlc;

        final mutasiId = _uuid.v4();
        final mutasi = MutasiStok(
          id: mutasiId,
          waktuMutasi: waktuStr,
          obatId: item.obatId,
          batchId: line.batch.id,
          nomorBatchSnapshot: line.batch.nomorBatch,
          tanggalEdSnapshot: line.batch.tanggalEd,
          jenisMutasi: JenisMutasi.returPelangganKarantina,
          qtyMasuk: line.qtyDasar,
          qtyKeluar: 0,
          // Retur pelanggan hanya menambah stok karantina, tidak menambah stok aktif maupun mengunci status_batch aktif.
          efekStokAktif: 0,
          efekStokKarantina: line.qtyDasar,
          satuanInput: satuanDasarObat,
          qtyInput: line.qtyDasar,
          faktorKonversiInput: 1,
          hargaSatuanDasar: line.batch.hargaBeliSatuanDasar,
          saldoAkhirBatch: saldoAktifBatch < 0 ? 0 : saldoAktifBatch,
          saldoAkhirObat: saldoAktifObat < 0 ? 0 : saldoAktifObat,
          jenisRef: 'retur_penjualan',
          noDokumenRef: nomorRetur,
          sumberAtauTujuan: detail.infoFarmasi.namaPasien,
          petugas: petugasFinal,
          catatan: 'Retur ${detail.transaksi.nomorNota}: $cleanAlasan',
          sourceDeviceId: hlcAlloc?.deviceId,
          hlcTimestamp: hlcAlloc?.hlc,
        );
        final mutasiMap = await insertMutasiStok(
          txn,
          mutasi,
          includeV5: hasV5,
        );
        returMutasiMaps.add(mutasiMap);

        final returItem = ReturPenjualanItem(
          id: _uuid.v4(),
          returPenjualanId: returId,
          transaksiItemId: item.id,
          batchId: line.batch.id,
          mutasiStokId: mutasiId,
          qtyDasar: line.qtyDasar,
          nilaiReturItem: line.nilaiReturItem,
          urutanBaris: rIdx + 1,
        );
        await txn.insert(
          'retur_penjualan_item',
          returItem.toDbMap(includeV5: hasV5),
        );
        returItemMaps.add(returItem.toDbMap(includeV5: true));
      }

      // Jurnal Fase 5 (brief Bagian 4.6): nilai retur membalik pendapatan,
      // PPN keluaran, tuslah, dan pembulatan secara proporsional, sisi kredit
      // memotong piutang lebih dulu lalu kas/bank untuk refund. HPP retur
      // mengembalikan persediaan seharga biaya batch yang diretur.
      if (hasV9) {
        final tanggalJurnal = waktuStr.substring(0, 10);
        final nilaiTitipan = pendingRows.fold(0, (total, line) =>
            total + line.qtyDasar * line.setoranSatuanDasar);
        if (nilaiTitipan > 0) {
          await _jurnalRepository.postInTxn(
            txn, tipeSumber: 'konsinyasi_balik', sumberId: returId,
            peran: 'titipan', tanggal: tanggalJurnal, noBukti: nomorRetur,
            dibuatOleh: petugasFinal, now: now,
            baris: [
              JurnalBarisInput(kodeAkun: AkunKode.utangKonsinyasi, debit: nilaiTitipan),
              JurnalBarisInput(kodeAkun: AkunKode.hppPenjualan, kredit: nilaiTitipan),
            ],
          );
        }
        if (totalNilaiRetur > 0) {
        final akunRefund =
            effectiveMetodeRefund == MetodeBayar.transfer ||
                effectiveMetodeRefund == MetodeBayar.qris
            ? AkunKode.bank
            : AkunKode.kas;
        await _jurnalRepository.postInTxn(
          txn,
          tipeSumber: 'retur_penjualan',
          sumberId: returId,
          peran: 'nilai',
          tanggal: tanggalJurnal,
          tanggalKas: nilaiRefund > 0 ? tanggalJurnal : null,
          baris: <JurnalBarisInput>[
            if (dppReturFinal > 0)
              JurnalBarisInput(
                kodeAkun: AkunKode.returPenjualan,
                debit: dppReturFinal,
                memo: 'Retur ${detail.transaksi.nomorNota}',
              ),
            if (ppnRetur > 0)
              JurnalBarisInput(
                kodeAkun: AkunKode.ppnKeluaran,
                debit: ppnRetur,
                memo: 'PPN keluaran retur $nomorRetur',
              ),
            if (tuslahRetur > 0)
              JurnalBarisInput(
                kodeAkun: AkunKode.tuslahEmbalase,
                debit: tuslahRetur,
                memo: 'Tuslah retur $nomorRetur',
              ),
            if (pembulatanRetur > 0)
              JurnalBarisInput(
                kodeAkun: AkunKode.pembulatanPenjualan,
                debit: pembulatanRetur,
                memo: 'Pembulatan retur $nomorRetur',
              )
            else if (pembulatanRetur < 0)
              JurnalBarisInput(
                kodeAkun: AkunKode.pembulatanPenjualan,
                kredit: -pembulatanRetur,
                memo: 'Pembulatan retur $nomorRetur',
              ),
            if (nilaiPotongPiutang > 0)
              JurnalBarisInput(
                kodeAkun: AkunKode.piutang,
                kredit: nilaiPotongPiutang,
                memo: 'Potong piutang $nomorRetur',
              ),
            if (nilaiRefund > 0)
              JurnalBarisInput(
                kodeAkun: akunRefund,
                kredit: nilaiRefund,
                memo: 'Refund $nomorRetur',
              ),
          ],
          keterangan:
              'Retur penjualan ${detail.transaksi.nomorNota}: $cleanAlasan',
          dibuatOleh: petugasFinal,
          now: now,
        );
        }

        final totalHppRetur = await _hitungHppReturInTxn(
          txn,
          pendingRows: pendingRows,
          modePkp: pengaturan.modePkp,
        );
        if (totalHppRetur > 0) {
          await _jurnalRepository.postInTxn(
            txn,
            tipeSumber: 'hpp_retur',
            sumberId: returId,
            peran: 'hpp',
            tanggal: tanggalJurnal,
            baris: <JurnalBarisInput>[
              JurnalBarisInput(
                kodeAkun: AkunKode.persediaan,
                debit: totalHppRetur,
                memo: 'Persediaan masuk karantina $nomorRetur',
              ),
              JurnalBarisInput(
                kodeAkun: AkunKode.hppPenjualan,
                kredit: totalHppRetur,
                memo: 'Balik HPP $nomorRetur',
              ),
            ],
            keterangan: 'HPP retur ${detail.transaksi.nomorNota}',
            dibuatOleh: petugasFinal,
            now: now,
          );
        }
      }

      final totalSoldDasar = detail.items.fold<int>(
        0,
        (sum, d) => sum + d.item.qtyDasar,
      );
      final totalReturnedBefore = detail.items.fold<int>(
        0,
        (sum, d) => sum + d.totalQtyDiretur,
      );
      final totalReturnedNow = pendingRows.fold<int>(
        0,
        (sum, l) => sum + l.qtyDasar,
      );
      final nextStatus = (totalReturnedBefore + totalReturnedNow >= totalSoldDasar)
          ? StatusTransaksi.returPenuh
          : StatusTransaksi.returSebagian;

      // Patch piutang dihitung lebih dulu agar status_transaksi, sisa_piutang,
      // dan status_bayar ditulis dalam SATU UPDATE. Trigger immutable menolak
      // UPDATE lanjutan setelah status menjadi retur_penuh.
      int? sisaPiutangBaru;
      StatusPiutang? statusPiutangBaru;
      if (isTempo && nilaiPotongPiutang > 0 && sisaPiutangLama != null) {
        sisaPiutangBaru = sisaPiutangLama - nilaiPotongPiutang;
        statusPiutangBaru =
            sisaPiutangBaru == 0 ? StatusPiutang.lunas : StatusPiutang.aktif;
      }

      await txn.update(
        'transaksi',
        <String, Object?>{
          'status_transaksi': nextStatus.dbValue,
          if (sisaPiutangBaru != null) ...<String, Object?>{
            'sisa_piutang': sisaPiutangBaru,
            'status_bayar': StatusBayar.hitung(
              statusTransaksi: nextStatus,
              metodeBayar: MetodeBayar.tempo,
              sisaPiutang: sisaPiutangBaru,
            ).dbValue,
          },
        },
        where: 'id = ?',
        whereArgs: <Object?>[transaksiId],
      );

      if (sisaPiutangBaru != null && piutangAktif != null) {
        final sisaBaru = sisaPiutangBaru;
        final statusBaru = statusPiutangBaru!;
        await txn.update(
          'piutang',
          <String, Object?>{
            'sisa_piutang': sisaBaru,
            'status': statusBaru.dbValue,
            'updated_at': nowIso,
          },
          where: 'id = ?',
          whereArgs: <Object?>[piutangAktif.id],
        );
        await insertAuditApotekInTxn(
          txn,
          now: now,
          aksi: 'piutang_dipotong_retur',
          entitas: 'piutang',
          entitasId: piutangAktif.id,
          detail: <String, Object?>{
            'nomor_piutang': piutangAktif.nomorPiutang,
            'nomor_retur': nomorRetur,
            'nilai_potong_piutang': nilaiPotongPiutang,
            'sisa_baru': sisaBaru,
            'status_baru': statusBaru.dbValue,
          },
          uuid: _uuid,
        );
      }

      if (hasV5) {
        await enqueueOutboxEvent(
          txn,
          aggregateType: 'retur_penjualan',
          aggregateId: returId,
          eventType: 'retur_penjualan_created',
          hlcOverride: lastHlc,
          payload: <String, Object?>{
            'retur': returHeader.toDbMap(includeV5: true, includeV9: hasV9)
              ..remove('shift_refund_id'),
            if (shiftRefund != null || luarShift)
              'shift_refund_id': shiftRefund?.id,
            'items': returItemMaps,
            'mutasi_list': returMutasiMaps,
            'transaksi_status': nextStatus.dbValue,
            if (sisaPiutangBaru != null)
              'transaksi_piutang': <String, Object?>{
                'sisa_piutang': sisaPiutangBaru,
                'status_bayar': StatusBayar.hitung(
                  statusTransaksi: nextStatus,
                  metodeBayar: MetodeBayar.tempo,
                  sisaPiutang: sisaPiutangBaru,
                ).dbValue,
              },
            if (piutangAktif != null && nilaiPotongPiutang > 0)
              'piutang_update': <String, Object?>{
                'id': piutangAktif.id,
                'sisa_piutang': piutangAktif.sisaPiutang - nilaiPotongPiutang,
                'status': (piutangAktif.sisaPiutang - nilaiPotongPiutang) == 0
                    ? StatusPiutang.lunas.dbValue
                    : StatusPiutang.aktif.dbValue,
                'updated_at': nowIso,
              },
          },
          now: now,
          uuid: _uuid,
        );
      }
      if (luarShift && versiRetur >= 27) {
        await simpanAuditReturLuarShift(txn, returId, now);
      }
    });

    return (await getTransaksiDetail(transaksiId))!;
  }

  Future<TransaksiDetail?> getTransaksiDetail(String transaksiId) async {
    return _getTransaksiDetailInExecutor(_db, transaksiId);
  }

  Future<List<TransaksiSummary>> listTransaksiSummaries({
    String query = '',
    StatusTransaksi? statusFilter,
    Set<StatusTransaksi>? statusFilterIn,
    String? tanggalIso,
  }) async {
    final whereClauses = <String>[];
    final args = <Object?>[];

    if (statusFilter != null) {
      whereClauses.add('t.status_transaksi = ?');
      args.add(statusFilter.dbValue);
    }
    if (statusFilterIn != null && statusFilterIn.isNotEmpty) {
      final placeholders =
          List<String>.filled(statusFilterIn.length, '?').join(', ');
      whereClauses.add('t.status_transaksi IN ($placeholders)');
      args.addAll(statusFilterIn.map((s) => s.dbValue));
    }
    if (tanggalIso != null && tanggalIso.trim().isNotEmpty) {
      whereClauses.add('substr(t.waktu_transaksi, 1, 10) = ?');
      args.add(tanggalIso.trim());
    }

    final whereSql =
        whereClauses.isEmpty ? '' : 'WHERE ${whereClauses.join(' AND ')}';

    final rows = await _db.rawQuery('''
      SELECT
        t.*,
        f.kategori_kepatuhan,
        f.nama_pasien,
        f.peringatan_rantai_dingin_tampil,
        (SELECT COUNT(*) FROM transaksi_item ti WHERE ti.transaksi_id = t.id) AS jumlah_jenis_item,
        (SELECT COALESCE(SUM(ti.qty_dasar), 0) FROM transaksi_item ti WHERE ti.transaksi_id = t.id) AS total_qty_dasar,
        (SELECT COALESCE(MAX(ti.is_lasa_snapshot), 0) FROM transaksi_item ti WHERE ti.transaksi_id = t.id) AS has_lasa
      FROM transaksi t
      JOIN transaksi_info_farmasi f ON f.transaksi_id = t.id
      $whereSql
      ORDER BY t.waktu_transaksi DESC, t.created_at DESC, t.id DESC
    ''', args);

    final hasV5 = await hasV5SyncSchema(_db);
    final voidVsReturIds = hasV5
        ? await _listOpenVoidVsReturTransaksiIds(_db)
        : const <String>{};

    final normalizedQuery = query.trim().toLowerCase();
    final results = <TransaksiSummary>[];

    for (final row in rows) {
      final trx = Transaksi.fromDbMap(row);
      final namaPasien = row['nama_pasien'] as String?;
      if (normalizedQuery.isNotEmpty) {
        final matchNota = trx.nomorNota.toLowerCase().contains(normalizedQuery);
        final matchPasien =
            (namaPasien ?? '').toLowerCase().contains(normalizedQuery);
        final matchKasir =
            trx.namaKasir.toLowerCase().contains(normalizedQuery);
        if (!matchNota && !matchPasien && !matchKasir) continue;
      }

      results.add(
        TransaksiSummary(
          transaksi: trx,
          kategoriKepatuhan:
              KategoriKepatuhan.fromDb(row['kategori_kepatuhan'] as String),
          jumlahJenisItem: (row['jumlah_jenis_item'] as int?) ?? 0,
          totalQtyDasar: (row['total_qty_dasar'] as int?) ?? 0,
          hasLasa: ((row['has_lasa'] as int?) ?? 0) == 1,
          hasColdChain:
              ((row['peringatan_rantai_dingin_tampil'] as int?) ?? 0) == 1,
          namaPasien: namaPasien,
          hasKonflikVoidVsRetur: voidVsReturIds.contains(trx.id),
        ),
      );
    }
    return results;
  }

  Future<RingkasanHarian> getRingkasanHarian({DateTime? tanggal}) async {
    final targetDate = formatIsoDate(tanggal ?? _clock());
    final hasV5 = await hasV5SyncSchema(_db);
    final openVoidVsReturIds = hasV5
        ? await _listOpenVoidVsReturTransaksiIds(_db)
        : const <String>{};
    final rows = await _db.query(
      'transaksi',
      where: 'substr(waktu_transaksi, 1, 10) = ?',
      whereArgs: <Object?>[targetDate],
    );
    final returRows = await _db.rawQuery(
      '''
      SELECT
        rp.transaksi_id,
        rp.total_nilai_retur,
        t.status_transaksi,
        substr(t.waktu_transaksi, 1, 10) AS tanggal_transaksi_asal,
        COALESCE(rp.metode_refund, t.metode_bayar) AS metode_refund_efektif
      FROM retur_penjualan rp
      JOIN transaksi t ON t.id = rp.transaksi_id
      WHERE substr(rp.waktu_retur, 1, 10) = ?
      ''',
      <Object?>[targetDate],
    );

    final crossDayVoidRows = await _db.query(
      'transaksi',
      where:
          "status_transaksi = 'dibatalkan' AND substr(COALESCE(dibatalkan_pada, ''), 1, 10) = ? AND substr(waktu_transaksi, 1, 10) != ?",
      whereArgs: <Object?>[targetDate, targetDate],
    );

    final konflikTrxIdsHariIni = <String>{};
    var selesaiCount = 0;
    var batalCount = 0;
    var totalKotor = 0;
    var tunaiKotor = 0;
    var nonTunaiKotor = 0;

    for (final row in rows) {
      final trx = Transaksi.fromDbMap(row);
      if (openVoidVsReturIds.contains(trx.id)) {
        konflikTrxIdsHariIni.add(trx.id);
      }
      final voidDateIso = (trx.dibatalkanPada ?? '').length >= 10
          ? trx.dibatalkanPada!.substring(0, 10)
          : null;
      final isSameDayVoid = trx.statusTransaksi == StatusTransaksi.dibatalkan &&
          (voidDateIso == null || voidDateIso == targetDate);
      if (isSameDayVoid) {
        batalCount++;
        continue;
      }
      // Transaksi yang di-void pada hari lain tetap dicatat pada omzet historis hari asal agar tutup kas lampau tidak berubah retroaktif.
      selesaiCount++;
      totalKotor += trx.totalBayar;
      if (trx.metodeBayar == MetodeBayar.tunai) {
        tunaiKotor += trx.totalBayar;
      } else {
        nonTunaiKotor += trx.totalBayar;
      }
    }

    var voidLintasHariCount = 0;
    var totalVoidLintasHari = 0;
    var totalVoidTunaiLintasHari = 0;
    var totalVoidNonTunaiLintasHari = 0;
    for (final row in crossDayVoidRows) {
      final trx = Transaksi.fromDbMap(row);
      if (openVoidVsReturIds.contains(trx.id)) {
        konflikTrxIdsHariIni.add(trx.id);
      }
      voidLintasHariCount++;
      batalCount++;
      totalVoidLintasHari += trx.totalBayar;
      if (trx.metodeBayar == MetodeBayar.tunai) {
        totalVoidTunaiLintasHari += trx.totalBayar;
      } else {
        totalVoidNonTunaiLintasHari += trx.totalBayar;
      }
    }

    var returCount = 0;
    var returLintasHariCount = 0;
    var totalReturHariIni = 0;
    var totalRefundTunai = 0;
    var totalRefundNonTunai = 0;

    for (final r in returRows) {
      final trxId = r['transaksi_id'] as String?;
      final statusTrx = r['status_transaksi'] as String?;
      if (trxId != null && openVoidVsReturIds.contains(trxId)) {
        konflikTrxIdsHariIni.add(trxId);
      }
      // Hindari pengurangan ganda bila transaksi sudah dibatalkan (void) pada konflik Void vs Retur.
      if (statusTrx == StatusTransaksi.dibatalkan.dbValue) {
        if (trxId != null) konflikTrxIdsHariIni.add(trxId);
        continue;
      }
      returCount++;
      final nilai = (r['total_nilai_retur'] as int?) ?? 0;
      totalReturHariIni += nilai;
      final tglAsal = r['tanggal_transaksi_asal'] as String?;
      if (tglAsal != null && tglAsal != targetDate) {
        returLintasHariCount++;
      }
      final metodeStr = (r['metode_refund_efektif'] as String?) ?? 'tunai';
      if (metodeStr == MetodeBayar.tunai.dbValue) {
        totalRefundTunai += nilai;
      } else {
        totalRefundNonTunai += nilai;
      }
    }

    final bersih = totalKotor - totalReturHariIni - totalVoidLintasHari;
    final tunaiBersih =
        tunaiKotor - totalRefundTunai - totalVoidTunaiLintasHari;
    final nonTunaiBersih =
        nonTunaiKotor - totalRefundNonTunai - totalVoidNonTunaiLintasHari;

    return RingkasanHarian(
      jumlahTransaksiSelesai: selesaiCount,
      jumlahDibatalkan: batalCount,
      jumlahVoidLintasHari: voidLintasHariCount,
      jumlahRetur: returCount,
      jumlahReturLintasHari: returLintasHariCount,
      totalOmzetKotor: totalKotor,
      totalReturHariIni: totalReturHariIni,
      totalVoidLintasHari: totalVoidLintasHari,
      totalOmzetBersih: bersih,
      totalTunaiKotor: tunaiKotor,
      totalRefundTunai: totalRefundTunai,
      totalVoidTunaiLintasHari: totalVoidTunaiLintasHari,
      totalTunai: tunaiBersih,
      totalNonTunaiKotor: nonTunaiKotor,
      totalRefundNonTunai: totalRefundNonTunai,
      totalVoidNonTunaiLintasHari: totalVoidNonTunaiLintasHari,
      totalNonTunai: nonTunaiBersih,
      jumlahKonflikVoidVsRetur: konflikTrxIdsHariIni.length,
    );
  }

  Future<Set<String>> _listOpenVoidVsReturTransaksiIds(
    DatabaseExecutor executor,
  ) async {
    final rows = await executor.rawQuery(
      '''
      SELECT DISTINCT entitas_id
      FROM sync_konflik
      WHERE status = 'terbuka'
        AND entitas_id IS NOT NULL
        AND ringkasan LIKE 'Konflik Void vs Retur%'
      ''',
    );
    return rows
        .map((r) => r['entitas_id'] as String?)
        .whereType<String>()
        .toSet();
  }

  Future<TransaksiDetail?> _getTransaksiDetailInExecutor(
    DatabaseExecutor executor,
    String transaksiId,
  ) async {
    final trxRows = await executor.query(
      'transaksi',
      where: 'id = ?',
      whereArgs: <Object?>[transaksiId],
      limit: 1,
    );
    if (trxRows.isEmpty) return null;
    final transaksi = Transaksi.fromDbMap(trxRows.first);

    final infoRows = await executor.query(
      'transaksi_info_farmasi',
      where: 'transaksi_id = ?',
      whereArgs: <Object?>[transaksiId],
      limit: 1,
    );
    if (infoRows.isEmpty) {
      throw const DomainValidationException(
        'Data kepatuhan farmasi transaksi tidak ditemukan.',
      );
    }
    final infoFarmasi = TransaksiInfoFarmasi.fromDbMap(infoRows.first);

    final hasV5 = await hasV5SyncSchema(executor);
    final childOrder = hasV5 ? 'urutan_baris ASC, id ASC' : 'id ASC';

    final itemRows = await executor.query(
      'transaksi_item',
      where: 'transaksi_id = ?',
      whereArgs: <Object?>[transaksiId],
      orderBy: childOrder,
    );
    final items = itemRows.map(TransaksiItem.fromDbMap).toList();

    final returHeaderRows = await executor.query(
      'retur_penjualan',
      where: 'transaksi_id = ?',
      whereArgs: <Object?>[transaksiId],
      orderBy: 'waktu_retur DESC, created_at DESC, id DESC',
    );
    final returHeaders = returHeaderRows.map(ReturPenjualan.fromDbMap).toList();

    final returDetails = <ReturPenjualanDetail>[];
    final returnedPerItemAndBatch = <String, Map<String, int>>{};

    for (final header in returHeaders) {
      final riRows = await executor.query(
        'retur_penjualan_item',
        where: 'retur_penjualan_id = ?',
        whereArgs: <Object?>[header.id],
        orderBy: childOrder,
      );
      final riList = riRows.map(ReturPenjualanItem.fromDbMap).toList();
      for (final ri in riList) {
        final byBatch = returnedPerItemAndBatch.putIfAbsent(
          ri.transaksiItemId,
          () => <String, int>{},
        );
        byBatch[ri.batchId] = (byBatch[ri.batchId] ?? 0) + ri.qtyDasar;
      }
      returDetails.add(ReturPenjualanDetail(retur: header, items: riList));
    }

    final itemDetails = <TransaksiItemDetail>[];
    for (final item in items) {
      final batchRows = await executor.rawQuery('''
        SELECT b.*, m.jenis_mutasi AS asal FROM transaksi_item_batch b
        LEFT JOIN mutasi_stok m ON m.id = b.mutasi_stok_id
        WHERE b.transaksi_item_id = ?
        ORDER BY ${hasV5 ? 'b.urutan_baris ASC, ' : ''}b.id ASC
      ''', [item.id]);
      final batches = batchRows.map(TransaksiItemBatch.fromDbMap).toList();
      itemDetails.add(
        TransaksiItemDetail(
          item: item,
          isRacikan: batchRows.any((r) => r['asal'] == JenisMutasi.pemakaianRacikan.dbValue),
          batches: batches,
          qtyDireturPerBatch:
              returnedPerItemAndBatch[item.id] ?? const <String, int>{},
        ),
      );
    }

    var hasKonflikVoidVsRetur = false;
    if (hasV5) {
      final conflictRows = await executor.rawQuery(
        '''
        SELECT 1
        FROM sync_konflik
        WHERE status = 'terbuka'
          AND entitas_id = ?
          AND ringkasan LIKE 'Konflik Void vs Retur%'
        LIMIT 1
        ''',
        <Object?>[transaksiId],
      );
      hasKonflikVoidVsRetur = conflictRows.isNotEmpty;
    }

    return TransaksiDetail(
      transaksi: transaksi,
      infoFarmasi: infoFarmasi,
      items: itemDetails,
      returList: returDetails,
      hasKonflikVoidVsRetur: hasKonflikVoidVsRetur,
    );
  }

  Future<String> _generateNextDocNumber(
    DatabaseExecutor executor, {
    required String table,
    required String column,
    required String prefix,
    required DateTime date,
  }) async {
    final deviceCode = await getActiveDeviceCode(executor);
    final yyyymmdd = formatIsoDate(date).replaceAll('-', '');
    final docPrefix = '$prefix-$deviceCode-$yyyymmdd-';
    final rows = await executor.rawQuery(
      'SELECT $column AS doc_no FROM $table WHERE $column LIKE ?',
      <Object?>['$docPrefix%'],
    );
    var maxSeq = 0;
    final regex = RegExp(
      '^${RegExp.escape(prefix)}-${RegExp.escape(deviceCode)}-$yyyymmdd-(\\d+)\$',
    );
    for (final row in rows) {
      final docNo = (row['doc_no'] as String?) ?? '';
      final match = regex.firstMatch(docNo);
      if (match != null) {
        final seq = int.tryParse(match.group(1)!) ?? 0;
        if (seq > maxSeq) maxSeq = seq;
      }
    }
    final next = maxSeq + 1;
    return '$docPrefix${next.toString().padLeft(4, '0')}';
  }

  Future<List<BatchStokSummary>> _fetchBatchSummaries(
    DatabaseExecutor executor,
    Obat obat,
    DateTime hariIni,
  ) async {
    final heldIds = await getHeldBatchIds(executor, obatId: obat.id);
    final rows = await executor.rawQuery('''
      SELECT
        b.*,
        COALESCE(SUM(m.efek_stok_aktif), 0) AS saldo_aktif,
        COALESCE(SUM(m.efek_stok_karantina), 0) AS saldo_karantina
      FROM batch_obat b
      LEFT JOIN mutasi_stok m ON m.batch_id = b.id
      WHERE b.obat_id = ?
      GROUP BY b.id
      ORDER BY b.tanggal_ed ASC, b.tanggal_masuk ASC, b.nomor_batch ASC, b.id ASC
    ''', <Object?>[obat.id]);

    return rows.map((row) {
      final batch = BatchObat.fromDbMap(row);
      final saldoAktif = row['saldo_aktif'] as int;
      final saldoKarantina = row['saldo_karantina'] as int;
      final sisaHari = hitungSisaHariEd(batch.tanggalEd, hariIni);
      return BatchStokSummary(
        batch: batch,
        saldoAktif: saldoAktif,
        saldoKarantina: saldoKarantina,
        sisaHari: sisaHari,
        statusEd: evaluasiStatusEdDariSisaHari(
          sisaHari: sisaHari,
          statusReturPbf: obat.statusReturPbf,
          batasReturEdHari: obat.batasReturEdHari,
        ),
        ditahanRekonsiliasi: heldIds.contains(batch.id),
      );
    }).toList();
  }

  Future<int> _getSaldoAktifBatch(
    DatabaseExecutor executor,
    String batchId,
  ) async {
    final rows = await executor.rawQuery(
      'SELECT COALESCE(SUM(efek_stok_aktif), 0) AS saldo FROM mutasi_stok WHERE batch_id = ?',
      <Object?>[batchId],
    );
    return rows.first['saldo'] as int;
  }

  Future<int> _getSaldoAktifObat(
    DatabaseExecutor executor,
    String obatId,
  ) async {
    final rows = await executor.rawQuery(
      'SELECT COALESCE(SUM(efek_stok_aktif), 0) AS saldo FROM mutasi_stok WHERE obat_id = ?',
      <Object?>[obatId],
    );
    return rows.first['saldo'] as int;
  }
}

class _PendingReturLine {
  const _PendingReturLine({
    required this.itemDetail,
    required this.batch,
    required this.qtyDasar,
    required this.nilaiReturItem,
    required this.setoranSatuanDasar,
  });

  final TransaksiItemDetail itemDetail;
  final BatchObat batch;
  final int qtyDasar;
  final int nilaiReturItem;
  final int setoranSatuanDasar;
}
