import 'package:sqflite/sqflite.dart';

import '../../domain/enums/fase4_enums.dart';
import '../../domain/models/domain_exceptions.dart';
import '../../domain/models/laporan.dart';
import '../../domain/utils/rbac_evaluator.dart';
import '../db/app_database.dart';
import 'analitik_db_helper.dart';
import 'fase4_db_helper.dart';
import 'jurnal_repository.dart';
import 'konsinyasi_repository.dart';

/// Laporan Fase 5 (brief Bagian 5): Laba Rugi (akrual), Arus Kas (basis kas),
/// Neraca (posisi), diagnostik subledger, dan label Parsial. Semua laporan
/// membaca jurnal + jurnal_baris + akun; tabel dokumen hanya untuk drilldown
/// dan pemeriksaan silang.
class LaporanRepository {
  LaporanRepository(this._appDb);

  final AppDatabase _appDb;

  Database get _db => _appDb.db;

  static const _tipeOperasi = <String>{
    'penjualan',
    'hpp_penjualan',
    'retur_penjualan',
    'hpp_retur',
    'void_penjualan',
    'void_hpp',
    'pembayaran_utang',
    'setoran_konsinyasi',
    'potongan_retur_pbf',
    'penyesuaian_batal',
    'piutang',
    'pelunasan_piutang',
    'beban',
    'opname',
    'pemusnahan',
    'pemakaian_internal',
    'penarikan_recall',
    'koreksi',
  };

  // ---------------------------------------------------------------------------
  // Laba Rugi
  // ---------------------------------------------------------------------------

  /// RBAC baca laporan (kriteria 21) ditekan di lapisan data: kasir dan TTK
  /// tidak dapat membuka laporan walau memanggil repository langsung. Tidak
  /// berlaku pada DB tanpa pengguna aktif (mis. tes/instalasi baru).
  Future<void> _wajibBolehBacaLaporan(String? aktorId) async {
    if (!await hasActivePenggunaInExecutor(_db)) return;
    if (aktorId == null || aktorId.trim().isEmpty) {
      throw const AuthorizationException(
        'Laporan keuangan hanya dapat dibuka oleh APJ atau Apoteker '
        'Pendamping. Pilih pengguna apoteker terlebih dahulu.',
      );
    }
    final aktor = await loadPenggunaInExecutor(_db, aktorId);
    if (aktor == null) {
      throw const AuthorizationException(
        'Petugas otorisasi laporan tidak ditemukan.',
      );
    }
    RbacEvaluator.assertAllowed(
      aktor: aktor,
      aksi: AksiRbac.bacaLaporanKeuangan,
    );
  }

  Future<LaporanLabaRugi> labaRugi({
    required String tanggalAwal,
    required String tanggalAkhir,
    String? aktorId,
  }) async {
    await _wajibBolehBacaLaporan(aktorId);
    final saldo = await _agregatPerAkun(
      tanggalMulai: tanggalAwal,
      tanggalSampai: tanggalAkhir,
    );
    int nilai(String kode) => saldo.sisi(kode);

    final penjualanBruto = nilai('4-1000');
    final diskon = nilai('4-1300');
    final retur = nilai('4-1200');
    final penjualanNeto = penjualanBruto - diskon - retur;
    final tuslah = nilai('4-1100');
    final pembulatan = nilai('4-1400');
    final pendapatanNeto = penjualanNeto + tuslah + pembulatan;
    final hpp = nilai('5-1000');
    final labaKotor = pendapatanNeto - hpp;

    var bebanOperasional = 0;
    for (final entry in saldo.byKode.entries) {
      if (entry.key.startsWith('6-')) bebanOperasional += entry.value.neto;
    }
    final labaOperasi = labaKotor - bebanOperasional;
    var pendapatanLain = 0;
    var bebanLain = 0;
    for (final entry in saldo.byKode.entries) {
      if (entry.key.startsWith('7-')) pendapatanLain += entry.value.neto;
      if (entry.key.startsWith('8-')) bebanLain += entry.value.neto;
    }
    final labaBersih = labaOperasi + pendapatanLain - bebanLain;

    final baris = <BarisLabaRugi>[
      BarisLabaRugi(
        label: 'Penjualan bruto',
        nilai: penjualanBruto,
        penanda: false,
        akunKode: const <String>['4-1000'],
      ),
      BarisLabaRugi(
        label: 'Diskon penjualan',
        nilai: diskon,
        penanda: false,
        akunKode: const <String>['4-1300'],
      ),
      BarisLabaRugi(
        label: 'Retur penjualan',
        nilai: retur,
        penanda: false,
        akunKode: const <String>['4-1200'],
      ),
      BarisLabaRugi(
        label: 'Penjualan neto',
        nilai: penjualanNeto,
        penanda: true,
        akunKode: const <String>['4-1000', '4-1300', '4-1200'],
      ),
      BarisLabaRugi(
        label: 'Tuslah dan embalase',
        nilai: tuslah,
        penanda: false,
        akunKode: const <String>['4-1100'],
      ),
      BarisLabaRugi(
        label: 'Pembulatan',
        nilai: pembulatan,
        penanda: false,
        akunKode: const <String>['4-1400'],
      ),
      BarisLabaRugi(
        label: 'Pendapatan neto',
        nilai: pendapatanNeto,
        penanda: true,
        akunKode: const <String>[
          '4-1000', '4-1300', '4-1200', '4-1100', '4-1400',
        ],
      ),
      BarisLabaRugi(
        label: 'HPP Penjualan',
        nilai: hpp,
        penanda: false,
        akunKode: const <String>['5-1000'],
      ),
      BarisLabaRugi(
        label: 'Laba kotor',
        nilai: labaKotor,
        penanda: true,
        akunKode: const <String>[
          '4-1000', '4-1300', '4-1200', '4-1100', '4-1400', '5-1000',
        ],
      ),
      BarisLabaRugi(
        label: 'Beban operasional',
        nilai: bebanOperasional,
        penanda: false,
        akunKode: saldo.byKode.keys
            .where((k) => k.startsWith('6-') && saldo.byKode[k]!.neto != 0)
            .toList(),
      ),
      BarisLabaRugi(
        label: 'Laba operasi',
        nilai: labaOperasi,
        penanda: true,
        akunKode: <String>[
          ...saldo.byKode.keys.where(
            (k) => k.startsWith('4-') || k.startsWith('5-') || k.startsWith('6-'),
          ),
        ],
      ),
      BarisLabaRugi(
        label: 'Pendapatan lain',
        nilai: pendapatanLain,
        penanda: false,
        akunKode: saldo.byKode.keys
            .where((k) => k.startsWith('7-') && saldo.byKode[k]!.neto != 0)
            .toList(),
      ),
      BarisLabaRugi(
        label: 'Beban lain (termasuk pemusnahan dan opname kurang)',
        nilai: bebanLain,
        penanda: false,
        akunKode: saldo.byKode.keys
            .where((k) => k.startsWith('8-') && saldo.byKode[k]!.neto != 0)
            .toList(),
      ),
      BarisLabaRugi(
        label: 'Laba bersih',
        nilai: labaBersih,
        penanda: true,
        akunKode: <String>[
          ...saldo.byKode.keys.where(
            (k) =>
                k.startsWith('4-') ||
                k.startsWith('5-') ||
                k.startsWith('6-') ||
                k.startsWith('7-') ||
                k.startsWith('8-'),
          ),
        ],
      ),
    ];
    return LaporanLabaRugi(
      tanggalAwal: tanggalAwal,
      tanggalAkhir: tanggalAkhir,
      baris: baris,
    );
  }

  // ---------------------------------------------------------------------------
  // Arus Kas
  // ---------------------------------------------------------------------------

  Future<LaporanArusKas> arusKas({
    required String tanggalAwal,
    required String tanggalAkhir,
    String? aktorId,
  }) async {
    await _wajibBolehBacaLaporan(aktorId);
    return _db.transaction((txn) => _arusKas(txn, tanggalAwal, tanggalAkhir));
  }

  Future<LaporanArusKas> _arusKas(
    DatabaseExecutor db, String tanggalAwal, String tanggalAkhir,
  ) async {
    final jurnal = await tabelJurnalEfektif(db);
    // Saldo awal kas/bank: jurnal saldo_awal dengan tanggal_kas < awal.
    final saldoAwalRows = await db.rawQuery(
      'SELECT a.kode AS kode, b.debit AS debit, b.kredit AS kredit '
      'FROM $jurnal j '
      'JOIN jurnal_baris b ON b.jurnal_id = j.id '
      'JOIN akun a ON a.id = b.akun_id '
      "WHERE j.tipe_sumber = 'saldo_awal' AND j.tanggal_kas IS NOT NULL "
      'AND j.tanggal_kas < ? AND a.kode IN (?, ?)',
      <Object?>[tanggalAwal, AkunKode.kas, AkunKode.bank],
    );
    var saldoAwalKas = 0;
    var saldoAwalBank = 0;
    for (final row in saldoAwalRows) {
      final kode = row['kode'] as String;
      final neto = ((row['debit'] as int?) ?? 0) - ((row['kredit'] as int?) ?? 0);
      if (kode == AkunKode.kas) {
        saldoAwalKas += neto;
      } else {
        saldoAwalBank += neto;
      }
    }

    // Mutasi kas/bank dalam periode, per tipe_sumber dan akun.
    final rows = await db.rawQuery(
      'SELECT a.kode AS kode, j.tipe_sumber AS tipe, '
      'b.debit AS debit, b.kredit AS kredit '
      'FROM $jurnal j '
      'JOIN jurnal_baris b ON b.jurnal_id = j.id '
      'JOIN akun a ON a.id = b.akun_id '
      'WHERE j.tanggal_kas IS NOT NULL AND j.tanggal_kas >= ? '
      'AND j.tanggal_kas <= ? AND a.kode IN (?, ?)',
      <Object?>[tanggalAwal, tanggalAkhir, AkunKode.kas, AkunKode.bank],
    );
    // kategori -> masuk/keluar -> {kas, bank}
    final kategori = <String, Map<bool, List<int>>>{};
    void tambah(String k, bool masuk, int kas, int bank) {
      final perArah = kategori.putIfAbsent(k, () => <bool, List<int>>{
        true: <int>[0, 0],
        false: <int>[0, 0],
      });
      perArah[masuk]![0] += kas;
      perArah[masuk]![1] += bank;
    }

    for (final row in rows) {
      final kode = row['kode'] as String;
      final tipe = row['tipe'] as String;
      final debit = (row['debit'] as int?) ?? 0;
      final kredit = (row['kredit'] as int?) ?? 0;
      final isKas = kode == AkunKode.kas;
      if (tipe == 'saldo_awal') {
        // Saldo awal dalam periode dihitung sebagai saldo awal, bukan arus.
        final neto = debit - kredit;
        if (isKas) {
          saldoAwalKas += neto;
        } else {
          saldoAwalBank += neto;
        }
        continue;
      }
      final kategoriTipe = _tipeOperasi.contains(tipe)
          ? 'operasi'
          : (tipe == 'aset_tetap'
              ? 'investasi'
              : (tipe == 'modal' || tipe == 'prive' ? 'pendanaan' : 'operasi'));
      if (debit > 0) {
        tambah(kategoriTipe, true, isKas ? debit : 0, isKas ? 0 : debit);
      }
      if (kredit > 0) {
        tambah(kategoriTipe, false, isKas ? kredit : 0, isKas ? 0 : kredit);
      }
    }

    final baris = <BarisArusKas>[];
    for (final k in const <String>['operasi', 'investasi', 'pendanaan']) {
      final perArah = kategori[k];
      if (perArah == null) continue;
      final masuk = perArah[true]!;
      final keluar = perArah[false]!;
      if (masuk[0] + masuk[1] > 0) {
        baris.add(
          BarisArusKas(
            kategori: k,
            masuk: true,
            kas: masuk[0],
            bank: masuk[1],
          ),
        );
      }
      if (keluar[0] + keluar[1] > 0) {
        baris.add(
          BarisArusKas(
            kategori: k,
            masuk: false,
            kas: keluar[0],
            bank: keluar[1],
          ),
        );
      }
    }

    var mutasiKas = 0;
    var mutasiBank = 0;
    for (final b in baris) {
      if (b.masuk) {
        mutasiKas += b.kas;
        mutasiBank += b.bank;
      } else {
        mutasiKas -= b.kas;
        mutasiBank -= b.bank;
      }
    }

    final bankDitahan = await hasSetoranReviewSchema(db)
        ? (await db.rawQuery('''
            SELECT COALESCE(SUM(s.nominal), 0)
            FROM konsinyasi_status_setoran s JOIN jurnal j ON j.id = s.jurnal_id
            WHERE s.status_setoran = 'ditahan' AND s.bank = 1
              AND j.tanggal_kas BETWEEN ? AND ?
          ''', [tanggalAwal, tanggalAkhir])).single.values.single as int
        : 0;
    return LaporanArusKas(
      tanggalAwal: tanggalAwal,
      tanggalAkhir: tanggalAkhir,
      baris: baris,
      saldoAwalKas: saldoAwalKas,
      saldoAwalBank: saldoAwalBank,
      saldoAkhirKas: saldoAwalKas + mutasiKas,
      saldoAkhirBank: saldoAwalBank + mutasiBank,
      setoranBankDitahan: bankDitahan,
    );
  }

  // ---------------------------------------------------------------------------
  // Neraca
  // ---------------------------------------------------------------------------

  Future<LaporanNeraca> neraca({required String tanggal, String? aktorId}) async {
    await _wajibBolehBacaLaporan(aktorId);
    final saldo = await _agregatPerAkun(tanggalSampai: tanggal);
    final tanggalMulai = await _tanggalMulaiPembukuan();

    final aset = <BarisNeraca>[];
    final kewajiban = <BarisNeraca>[];
    final ekuitas = <BarisNeraca>[];
    var totalAset = 0;
    var totalKewajiban = 0;
    var totalEkuitas = 0;
    var labaBerjalan = 0;

    for (final entry in saldo.byKode.entries) {
      final kode = entry.key;
      final info = entry.value;
      final isLabaRugi = kode.startsWith('4-') ||
          kode.startsWith('5-') ||
          kode.startsWith('6-') ||
          kode.startsWith('7-') ||
          kode.startsWith('8-');
      if (isLabaRugi) {
        // 4-xxxx dan 7-xxxx menambah laba; 5-xxxx (HPP), 6-xxxx (beban),
        // dan 8-xxxx (beban lain) mengurangi. `neto` akun beban sudah
        // positif di sisi normalnya, jadi harus dikurangkan.
        if (kode.startsWith('4-') || kode.startsWith('7-')) {
          labaBerjalan += info.neto;
        } else {
          labaBerjalan -= info.neto;
        }
        continue;
      }
      final baris = BarisNeraca(
        kode: kode,
        nama: info.nama,
        saldo: info.neto,
      );
      if (info.tipe == 'aset') {
        aset.add(baris);
        totalAset += info.neto;
      } else if (info.tipe == 'kewajiban') {
        kewajiban.add(baris);
        totalKewajiban += info.neto;
      } else if (info.tipe == 'ekuitas') {
        // Prive normal debit: pengurang ekuitas, tampil sebagai negatif.
        final isPengurang = kode == AkunKode.prive;
        ekuitas.add(
          BarisNeraca(
            kode: kode,
            nama: info.nama,
            saldo: isPengurang ? -info.neto : info.neto,
          ),
        );
        totalEkuitas += isPengurang ? -info.neto : info.neto;
      }
    }
    ekuitas.add(
      BarisNeraca(
        kode: 'LR',
        nama: 'Laba berjalan',
        saldo: labaBerjalan,
      ),
    );
    totalEkuitas += labaBerjalan;

    return LaporanNeraca(
      tanggal: tanggal,
      aset: aset,
      kewajiban: kewajiban,
      ekuitas: ekuitas,
      totalAset: totalAset,
      totalKewajiban: totalKewajiban,
      totalEkuitas: totalEkuitas,
      labaBerjalan: labaBerjalan,
      tanggalMulaiPembukuan: tanggalMulai,
    );
  }

  Future<String?> _tanggalMulaiPembukuan() async {
    final rows = await _db.query(
      'saldo_awal_akun',
      columns: <String>['MIN(tanggal_bukti) AS t'],
      where: "status = 'final'",
      limit: 1,
    );
    return rows.first['t'] as String?;
  }

  // ---------------------------------------------------------------------------
  // Diagnostik subledger dan label Parsial
  // ---------------------------------------------------------------------------

  Future<DiagnostikSubledger> diagnostikSubledger({
    required String tanggal,
    required int ambangPersen,
    String? aktorId,
  }) async {
    await _wajibBolehBacaLaporan(aktorId);
    final modePkp = await bacaModePkp(_db);
    final saldo = await _agregatPerAkun(tanggalSampai: tanggal);
    final nilaiJurnalPersediaan = saldo.sisi('1-1300');
    final nilaiJurnalPiutang = saldo.sisi('1-1200');
    final nilaiJurnalUtang = saldo.sisi('2-1000');
    final hanyaMilik = await hasKonsinyasiSchema(_db)
        ? 'AND b.supplier_konsinyasi_id IS NULL'
        : '';

    // Subledger persediaan: qty batch aktif/karantina x biaya batch.
    final batchRows = await _db.rawQuery(
      'SELECT b.id AS id, m.efek_aktif AS efek_aktif, m.efek_karantina AS '
      'efek_karantina, b.status_batch AS status_batch, '
      'COALESCE(b.hpp_tanpa_ppn, 0) AS hpp_tanpa_ppn, '
      'b.harga_beli_satuan_dasar AS harga_beli, '
      'COALESCE(o.harga_beli_referensi, 0) AS harga_beli_ref FROM ('
      'SELECT batch_id, SUM(efek_stok_aktif) AS efek_aktif, '
      'SUM(efek_stok_karantina) AS efek_karantina FROM mutasi_stok '
      'GROUP BY batch_id) m JOIN batch_obat b ON b.id = m.batch_id '
      'JOIN obat o ON o.id = b.obat_id '
      'WHERE (m.efek_aktif != 0 OR m.efek_karantina != 0) $hanyaMilik',
    );
    var subledgerPersediaan = 0;
    var subledgerLayakJual = 0;
    var subledgerKarantina = 0;
    var batchTanpaBiayaJumlah = 0;
    var batchTanpaBiayaQty = 0;
    var batchTanpaBiayaNilai = 0;
    for (final row in batchRows) {
      final efekAktif = (row['efek_aktif'] as int?) ?? 0;
      final efekKarantina = (row['efek_karantina'] as int?) ?? 0;
      final hppTanpaPpn = (row['hpp_tanpa_ppn'] as int?) ?? 0;
      final hargaBeli = (row['harga_beli'] as int?) ?? 0;
      final biaya = biayaPersediaanSatuan(
        modePkp: modePkp,
        hargaBeli: hargaBeli,
        hppTanpaPpn: hppTanpaPpn,
      );
      final qty = efekAktif + efekKarantina;
      if (biaya <= 0) {
        if (qty > 0) {
          batchTanpaBiayaJumlah++;
          batchTanpaBiayaQty += qty;
          // Estimasi nilai HPP yang hilang: qty x harga beli referensi obat.
          batchTanpaBiayaNilai +=
              qty * ((row['harga_beli_ref'] as int?) ?? 0);
        }
        continue;
      }
      final nilai = qty * biaya;
      subledgerPersediaan += nilai;
      if (efekAktif > 0) {
        subledgerLayakJual += efekAktif * biaya;
      }
      if (efekKarantina > 0) {
        subledgerKarantina += efekKarantina * biaya;
      }
    }

    // Subledger piutang.
    final piutangRows = await _db.rawQuery(
      "SELECT COALESCE(SUM(sisa_piutang), 0) AS total FROM piutang "
      "WHERE status = 'aktif'",
    );
    final subledgerPiutang = ((piutangRows.first['total'] as int?) ?? 0);

    // Subledger utang PBF: sisa faktur tempo diposting.
    final utangRows = await _db.rawQuery('''
      SELECT COALESCE(SUM(sisa), 0) AS total FROM (
        SELECT p.total_faktur
          - COALESCE(pay.dibayar, 0) - COALESCE(pay.potongan, 0) AS sisa
        FROM pembelian p
        LEFT JOIN (
          SELECT pembelian_id,
            SUM(CASE WHEN jenis_entri = 'pembayaran' THEN nominal ELSE 0 END)
              AS dibayar,
            SUM(CASE WHEN jenis_entri IN ('potongan_retur', 'penyesuaian_batal')
              THEN nominal ELSE 0 END) AS potongan
          FROM pembelian_pembayaran GROUP BY pembelian_id
        ) pay ON pay.pembelian_id = p.id
        WHERE p.status_faktur = 'diposting'
          AND p.metode_pembayaran = 'tempo'
      ) WHERE sisa > 0
    ''');
    final subledgerUtang = ((utangRows.first['total'] as int?) ?? 0);

    // Laba bersih untuk ambang: total 4-xxxx - 5/6/7/8-xxxx sejak tanggal
    // mulai sampai tanggal laporan (brief Bagian 4.9). Ambang dihitung dari
    // laba bersih periode berjalan.
    final labaBersih = await _labaBersihSampai(tanggal);
    final ambang = labaBersih > 0 ? labaBersih * ambangPersen ~/ 100 : 0;

    DiagnostikBaris buat(
      String nama,
      int jurnal,
      int subledger, {
      String? detail,
    }) {
      final selisih = jurnal - subledger;
      final dalam = selisih.abs() <= ambang;
      return DiagnostikBaris(
        nama: nama,
        nilaiJurnal: jurnal,
        nilaiSubledger: subledger,
        selisih: selisih,
        dalamAmbang: dalam,
        detail: detail,
      );
    }

    final baris = <DiagnostikBaris>[
      buat(
        'Persediaan (layak jual ${_rp(subledgerLayakJual)}, '
        'karantina ${_rp(subledgerKarantina)})',
        nilaiJurnalPersediaan,
        subledgerPersediaan,
      ),
      buat('Piutang usaha', nilaiJurnalPiutang, subledgerPiutang),
      buat('Utang PBF', nilaiJurnalUtang, subledgerUtang),
    ];

    return DiagnostikSubledger(
      tanggal: tanggal,
      ambangMaterialitas: ambang,
      baris: baris,
      batchTanpaBiaya: BatchTanpaBiaya(
        jumlahBatch: batchTanpaBiayaJumlah,
        totalQty: batchTanpaBiayaQty,
        nilaiHilang: batchTanpaBiayaNilai,
      ),
    );
  }

  Future<LabelLaporan> labelLaporan({
    required String tanggalAkhir,
    required int ambangPersen,
    String? aktorId,
  }) async {
    await _wajibBolehBacaLaporan(aktorId);
    final alasan = <String>[];

    final saldoAwalDraft = await _db.rawQuery(
      "SELECT COUNT(*) AS c FROM saldo_awal_akun WHERE status = 'draft'",
    );
    final saldoAwalFinal = await _db.rawQuery(
      "SELECT COUNT(*) AS c FROM saldo_awal_akun WHERE status = 'final'",
    );
    if (((saldoAwalDraft.first['c'] as int?) ?? 0) > 0 ||
        ((saldoAwalFinal.first['c'] as int?) ?? 0) == 0) {
      alasan.add('Saldo awal belum final');
    }

    final bebanRows = await _db.rawQuery(
      "SELECT COUNT(*) AS c FROM jurnal WHERE tipe_sumber = 'beban'",
    );
    if (((bebanRows.first['c'] as int?) ?? 0) == 0) {
      alasan.add('Belum ada jurnal beban non-kasir');
    }

    final diag = await diagnostikSubledger(
      tanggal: tanggalAkhir,
      ambangPersen: ambangPersen,
      aktorId: aktorId,
    );
    if (diag.perluRekonsiliasi) {
      alasan.add('Selisih subledger di atas ambang materialitas');
    }

    // Kriteria 9: nilai batch terjual tanpa biaya di atas ambang
    // materialitas membuat laba berlabel "HPP tidak lengkap".
    if (diag.batchTanpaBiaya.nilaiHilang > diag.ambangMaterialitas) {
      alasan.add(
        'HPP tidak lengkap: nilai batch tanpa biaya '
        '(${diag.batchTanpaBiaya.nilaiHilang}) melebihi ambang materialitas',
      );
    }

    final jumlahBarisTidakKonsisten = await _hitungJumlahBarisTidakKonsisten();
    if (jumlahBarisTidakKonsisten > 0) {
      alasan.add('Ada jurnal dengan jumlah baris tidak konsisten');
    }

    return LabelLaporan(
      parsial: alasan.isNotEmpty,
      alasan: alasan,
      perluRekonsiliasiSubledger: diag.perluRekonsiliasi,
      jumlahBarisTidakKonsisten: jumlahBarisTidakKonsisten,
    );
  }

  Future<int> _hitungJumlahBarisTidakKonsisten() async {
    final rows = await _db.rawQuery(
      'SELECT j.id FROM jurnal j WHERE j.jumlah_baris != '
      '(SELECT COUNT(*) FROM jurnal_baris b WHERE b.jurnal_id = j.id)',
    );
    return rows.length;
  }

  /// Ambang materialitas dari pengaturan (brief Bagian 4.2); default 2
  /// bila baris pengaturan belum ada.
  Future<int> bacaAmbangMaterialitasPersen() async {
    final rows = await _db.query(
      'pengaturan_apotek',
      columns: <String>['ambang_materialitas_persen'],
      limit: 1,
    );
    if (rows.isEmpty) return 2;
    return ((rows.first['ambang_materialitas_persen'] as int?) ?? 2);
  }

  Future<int> _labaBersihSampai(String tanggal) async {
    final tanggalMulai = await _tanggalMulaiPembukuan() ?? '0000-01-01';
    final saldo = await _agregatPerAkun(
      tanggalMulai: tanggalMulai,
      tanggalSampai: tanggal,
    );
    var laba = 0;
    for (final entry in saldo.byKode.entries) {
      final kode = entry.key;
      if (kode.startsWith('4-') ||
          kode.startsWith('7-')) {
        laba += entry.value.neto;
      } else if (kode.startsWith('5-') ||
          kode.startsWith('6-') ||
          kode.startsWith('8-')) {
        laba -= entry.value.neto;
      }
    }
    return laba;
  }

  // ---------------------------------------------------------------------------
  // Drilldown
  // ---------------------------------------------------------------------------

  Future<List<BarisDrilldownJurnal>> drilldownJurnal({
    required List<String> akunKode,
    required String tanggalAwal,
    required String tanggalAkhir,
    String? aktorId,
  }) async {
    final jurnal = await tabelJurnalEfektif(_db);
    await _wajibBolehBacaLaporan(aktorId);
    if (akunKode.isEmpty) return const <BarisDrilldownJurnal>[];
    final placeholders = List.filled(akunKode.length, '?').join(', ');
    final rows = await _db.rawQuery(
      'SELECT j.id AS jurnal_id, j.nomor_jurnal AS nomor_jurnal, '
      'j.tanggal AS tanggal, j.tipe_sumber AS tipe_sumber, '
      'a.kode AS kode_akun, a.nama AS nama_akun, b.debit AS debit, '
      'b.kredit AS kredit, b.memo AS memo, j.no_bukti AS no_bukti '
      'FROM $jurnal j '
      'JOIN jurnal_baris b ON b.jurnal_id = j.id '
      'JOIN akun a ON a.id = b.akun_id '
      'WHERE a.kode IN ($placeholders) AND j.tanggal >= ? AND j.tanggal <= ? '
      'ORDER BY j.tanggal, j.nomor_jurnal, b.urutan',
      <Object?>[...akunKode, tanggalAwal, tanggalAkhir],
    );
    return rows
        .map(
          (row) => BarisDrilldownJurnal(
            jurnalId: row['jurnal_id'] as String,
            nomorJurnal: row['nomor_jurnal'] as String,
            tanggal: row['tanggal'] as String,
            tipeSumber: row['tipe_sumber'] as String,
            kodeAkun: row['kode_akun'] as String,
            namaAkun: row['nama_akun'] as String,
            debit: (row['debit'] as int?) ?? 0,
            kredit: (row['kredit'] as int?) ?? 0,
            memo: row['memo'] as String?,
            noBukti: row['no_bukti'] as String?,
          ),
        )
        .toList(growable: false);
  }

  // ---------------------------------------------------------------------------
  // Helper agregat
  // ---------------------------------------------------------------------------

  Future<_AgregatAkun> _agregatPerAkun({
    String? tanggalMulai,
    required String tanggalSampai,
  }) async {
    final jurnal = await tabelJurnalEfektif(_db);
    final rows = await _db.rawQuery(
      'SELECT a.kode AS kode, a.nama AS nama, a.tipe AS tipe, '
      'a.saldo_normal AS saldo_normal, '
      'COALESCE(SUM(b.debit), 0) AS debit, COALESCE(SUM(b.kredit), 0) AS kredit '
      'FROM akun a '
      'LEFT JOIN ('
      '  SELECT b.akun_id AS akun_id, b.debit AS debit, b.kredit AS kredit '
      '  FROM jurnal_baris b JOIN $jurnal j ON j.id = b.jurnal_id '
      '  WHERE j.tanggal >= ? AND j.tanggal <= ?'
      ') b ON b.akun_id = a.id '
      'GROUP BY a.id ORDER BY a.kode',
      <Object?>[tanggalMulai ?? '0000-01-01', tanggalSampai],
    );
    final byKode = <String, _SaldoAkun>{};
    for (final row in rows) {
      final kode = row['kode'] as String;
      final debit = (row['debit'] as int?) ?? 0;
      final kredit = (row['kredit'] as int?) ?? 0;
      final isDebit = (row['saldo_normal'] as String) == 'debit';
      byKode[kode] = _SaldoAkun(
        nama: row['nama'] as String,
        tipe: row['tipe'] as String,
        isDebitNormal: isDebit,
        debit: debit,
        kredit: kredit,
      );
    }
    return _AgregatAkun(byKode: byKode);
  }

  String _rp(int nilai) => 'Rp$nilai';
}

class _SaldoAkun {
  const _SaldoAkun({
    required this.nama,
    required this.tipe,
    required this.isDebitNormal,
    required this.debit,
    required this.kredit,
  });

  final String nama;
  final String tipe;
  final bool isDebitNormal;
  final int debit;
  final int kredit;

  /// Saldo pada sisi normal akun: debit-normal = debit - kredit,
  /// kredit-normal = kredit - debit.
  int get neto => isDebitNormal ? debit - kredit : kredit - debit;
}

class _AgregatAkun {
  const _AgregatAkun({required this.byKode});

  final Map<String, _SaldoAkun> byKode;

  int sisi(String kode) => byKode[kode]?.neto ?? 0;
}
