import 'package:uuid/uuid.dart';

import '../../domain/enums/farmasi_enums.dart';
import '../../domain/models/obat.dart';
import '../../domain/utils/tanggal_ed_parser.dart';
import '../repositories/obat_repository.dart';
import '../repositories/stok_repository.dart';

class DummyDataSeeder {
  DummyDataSeeder({
    required ObatRepository obatRepository,
    required StokRepository stokRepository,
    Uuid? uuid,
    DateTime Function()? clock,
  })  : _obatRepository = obatRepository,
        _stokRepository = stokRepository,
        _uuid = uuid ?? const Uuid(),
        _clock = clock ?? DateTime.now;

  final ObatRepository _obatRepository;
  final StokRepository _stokRepository;
  final Uuid _uuid;
  final DateTime Function() _clock;

  Future<int> seedSampleCatalog() async {
    final now = _clock();
    final nowIso = now.toIso8601String();
    final existing = await _obatRepository.listObatSummaries(
      hariIni: now,
      includeArchived: true,
    );
    final existingSkus = existing.items.map((e) => e.obat.kodeSku).toSet();

    var insertedCount = 0;

    Future<void> ensureObat({
      required Obat obat,
      required List<SatuanObat> satuanList,
      String? legacySku,
      required Future<void> Function(SatuanObat dasar, List<SatuanObat> allSatuan)
          seedBatches,
    }) async {
      if (existingSkus.contains(obat.kodeSku) ||
          (legacySku != null && existingSkus.contains(legacySku))) {
        return;
      }
      await _obatRepository.saveObat(obat: obat, satuanList: satuanList);
      await seedBatches(satuanList.first, satuanList);
      insertedCount++;
    }

    String edOffset(int days) {
      final dt = DateTime.utc(now.year, now.month, now.day).add(Duration(days: days));
      return formatIsoDate(dt);
    }

    // 1. Obat Bebas: multi-batch mencakup ED lewat, Kritis <=30 hr, dan Aman.
    final pctId = _uuid.v4();
    await ensureObat(
      legacySku: 'OBT-9001',
      obat: Obat(
        id: pctId,
        kodeSku: 'DUM-0001',
        namaObat: 'Paracetamol 500 mg (Dummy)',
        zatAktif: 'Paracetamol',
        bentukSediaan: 'Tablet',
        kekuatan: '500 mg',
        golonganObat: GolonganObat.bebas,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 500,
        hargaBeliReferensi: 300,
        stokMinimal: 50,
        statusReturPbf: StatusReturPbf.bebas,
        lokasiRak: 'Rak Bebas - A1',
        kategoriTerapi: 'Analgesik & Antipiretik',
        nieBpom: 'DBL1234567801A1',
        indikasi: 'Meredakan demam dan nyeri ringan hingga sedang.',
        catatan: 'Data contoh dummy.',
        createdAt: nowIso,
        updatedAt: nowIso,
      ),
      satuanList: <SatuanObat>[
        SatuanObat(
          id: _uuid.v4(),
          obatId: pctId,
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 500,
          barcode: '8990000009011',
          isSatuanJualDefault: true,
        ),
        SatuanObat(
          id: _uuid.v4(),
          obatId: pctId,
          namaSatuan: 'Strip (10 Tab)',
          faktorKeDasar: 10,
          hargaJual: 4500,
          barcode: '8990000009012',
        ),
        SatuanObat(
          id: _uuid.v4(),
          obatId: pctId,
          namaSatuan: 'Box (100 Tab)',
          faktorKeDasar: 100,
          hargaJual: 42000,
          isSatuanBeliDefault: true,
        ),
      ],
      seedBatches: (dasar, all) async {
        await _stokRepository.catatStokMasuk(
          obatId: pctId,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'DUM-PCT-ED',
          tanggalEdInput: edOffset(-10),
          satuan: dasar,
          qtyInput: 12,
          hargaBeliSatuanInput: 300,
          sumberAtauTujuan: 'Stok Awal Dummy',
          catatan: 'Simulasi batch sudah ED (wajib diblokir jual).',
          waktuMutasiOverride: now.subtract(const Duration(days: 60)),
        );
        await _stokRepository.catatStokMasuk(
          obatId: pctId,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'DUM-PCT-KRT',
          tanggalEdInput: edOffset(18),
          satuan: dasar,
          qtyInput: 40,
          hargaBeliSatuanInput: 300,
          noDokumenRef: 'FAK-DUM-001',
          sumberAtauTujuan: 'Stok Awal Dummy (PBF Contoh Nusantara)',
          waktuMutasiOverride: now.subtract(const Duration(days: 30)),
        );
        await _stokRepository.catatStokMasuk(
          obatId: pctId,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'DUM-PCT-AMAN',
          tanggalEdInput: edOffset(360),
          satuan: all[2],
          qtyInput: 2,
          hargaBeliSatuanInput: 28000,
          noDokumenRef: 'FAK-DUM-002',
          sumberAtauTujuan: 'Stok Awal Dummy (PBF Contoh Nusantara)',
          waktuMutasiOverride: now.subtract(const Duration(days: 5)),
        );
      },
    );

    // 2. Bebas Terbatas + SP Prekursor + LASA + Waspada <=90 hr & Pra-Retur PBF.
    final preId = _uuid.v4();
    await ensureObat(
      legacySku: 'OBT-9002',
      obat: Obat(
        id: preId,
        kodeSku: 'DUM-0002',
        namaObat: 'Pseudoefedrin + Triprolidin (Dummy)',
        zatAktif: 'Pseudoefedrin HCl, Triprolidin HCl',
        bentukSediaan: 'Tablet',
        kekuatan: '60 mg / 2.5 mg',
        golonganObat: GolonganObat.bebasTerbatas,
        jenisSp: JenisSp.prekursor,
        wajibResep: false,
        isLasa: true,
        lemariKhususNpp: false,
        satuanDasar: 'Tablet',
        hargaJualDasar: 2500,
        hargaBeliReferensi: 1800,
        stokMinimal: 30,
        statusReturPbf: StatusReturPbf.batasHari,
        batasReturEdHari: 120,
        lokasiRak: 'Rak Prekursor - B2',
        kategoriTerapi: 'Dekongestan & Antihistamin',
        catatan: 'Data contoh dummy Prekursor + LASA.',
        createdAt: nowIso,
        updatedAt: nowIso,
      ),
      satuanList: <SatuanObat>[
        SatuanObat(
          id: _uuid.v4(),
          obatId: preId,
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 2500,
          isSatuanJualDefault: true,
        ),
        SatuanObat(
          id: _uuid.v4(),
          obatId: preId,
          namaSatuan: 'Strip (10 Tab)',
          faktorKeDasar: 10,
          hargaJual: 24000,
          barcode: '8990000009021',
          isSatuanBeliDefault: true,
        ),
      ],
      seedBatches: (dasar, all) async {
        await _stokRepository.catatStokMasuk(
          obatId: preId,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'DUM-PRE-WSP',
          tanggalEdInput: edOffset(65),
          satuan: all[1],
          qtyInput: 4,
          hargaBeliSatuanInput: 18000,
          noDokumenRef: 'SP-PRE-DUM-01',
          sumberAtauTujuan: 'Stok Awal Dummy (PBF Contoh Sentosa)',
          waktuMutasiOverride: now.subtract(const Duration(days: 20)),
        );
        await _stokRepository.catatStokMasuk(
          obatId: preId,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'DUM-PRE-RET',
          tanggalEdInput: edOffset(110),
          satuan: all[1],
          qtyInput: 5,
          hargaBeliSatuanInput: 18000,
          noDokumenRef: 'SP-PRE-DUM-02',
          sumberAtauTujuan: 'Stok Awal Dummy (PBF Contoh Sentosa)',
          waktuMutasiOverride: now.subtract(const Duration(days: 3)),
        );
      },
    );

    // 3. Obat Keras OWA dengan stok menipis.
    final owaId = _uuid.v4();
    await ensureObat(
      legacySku: 'OBT-9003',
      obat: Obat(
        id: owaId,
        kodeSku: 'DUM-0003',
        namaObat: 'Asam Mefenamat 500 mg (Dummy)',
        zatAktif: 'Asam Mefenamat',
        bentukSediaan: 'Kaplet',
        kekuatan: '500 mg',
        golonganObat: GolonganObat.keras,
        jenisSp: JenisSp.reguler,
        wajibResep: false,
        isOwa: true,
        batasMaksOwa: 20,
        lemariKhususNpp: false,
        satuanDasar: 'Kaplet',
        hargaJualDasar: 1200,
        hargaBeliReferensi: 750,
        stokMinimal: 40,
        statusReturPbf: StatusReturPbf.bebas,
        lokasiRak: 'Rak Etika - C1',
        kategoriTerapi: 'OAINS / Analgesik',
        indikasi: 'Nyeri gigi, nyeri otot, dismenore.',
        catatan: 'Data contoh dummy Keras OWA stok menipis.',
        createdAt: nowIso,
        updatedAt: nowIso,
      ),
      satuanList: <SatuanObat>[
        SatuanObat(
          id: _uuid.v4(),
          obatId: owaId,
          namaSatuan: 'Kaplet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1200,
          isSatuanJualDefault: true,
        ),
        SatuanObat(
          id: _uuid.v4(),
          obatId: owaId,
          namaSatuan: 'Strip (10 Kaplet)',
          faktorKeDasar: 10,
          hargaJual: 11000,
          barcode: '8990000009031',
          isSatuanBeliDefault: true,
        ),
      ],
      seedBatches: (dasar, _) async {
        await _stokRepository.catatStokMasuk(
          obatId: owaId,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'DUM-MEF-01',
          tanggalEdInput: edOffset(240),
          satuan: dasar,
          qtyInput: 25,
          hargaBeliSatuanInput: 750,
          sumberAtauTujuan: 'Stok Awal Dummy',
          waktuMutasiOverride: now.subtract(const Duration(days: 15)),
        );
      },
    );

    // 4. Obat Keras + SP OOT + LASA.
    final ootId = _uuid.v4();
    await ensureObat(
      legacySku: 'OBT-9004',
      obat: Obat(
        id: ootId,
        kodeSku: 'DUM-0004',
        namaObat: 'Tramadol 50 mg (Dummy)',
        zatAktif: 'Tramadol HCl',
        bentukSediaan: 'Kapsul',
        kekuatan: '50 mg',
        golonganObat: GolonganObat.keras,
        jenisSp: JenisSp.oot,
        wajibResep: true,
        isLasa: true,
        lemariKhususNpp: false,
        satuanDasar: 'Kapsul',
        hargaJualDasar: 3500,
        hargaBeliReferensi: 2300,
        stokMinimal: 20,
        statusReturPbf: StatusReturPbf.bebas,
        lokasiRak: 'Rak OOT Terkunci - D1',
        kategoriTerapi: 'Analgesik Sentral (OOT)',
        catatan: 'Data contoh dummy Keras + SP OOT.',
        createdAt: nowIso,
        updatedAt: nowIso,
      ),
      satuanList: <SatuanObat>[
        SatuanObat(
          id: _uuid.v4(),
          obatId: ootId,
          namaSatuan: 'Kapsul',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 3500,
          isSatuanJualDefault: true,
        ),
      ],
      seedBatches: (dasar, _) async {
        await _stokRepository.catatStokMasuk(
          obatId: ootId,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'DUM-TRM-01',
          tanggalEdInput: edOffset(75),
          satuan: dasar,
          qtyInput: 50,
          hargaBeliSatuanInput: 2300,
          noDokumenRef: 'SP-OOT-DUM-01',
          sumberAtauTujuan: 'Stok Awal Dummy (PBF Contoh Utama)',
          waktuMutasiOverride: now.subtract(const Duration(days: 10)),
        );
      },
    );

    // 5. Psikotropika: lemari khusus NPP + wajib resep terkunci + ada stok karantina.
    final psiId = _uuid.v4();
    await ensureObat(
      legacySku: 'OBT-9005',
      obat: Obat(
        id: psiId,
        kodeSku: 'DUM-0005',
        namaObat: 'Diazepam 5 mg (Dummy)',
        zatAktif: 'Diazepam',
        bentukSediaan: 'Tablet',
        kekuatan: '5 mg',
        golonganObat: GolonganObat.psikotropika,
        jenisSp: JenisSp.psikotropika,
        wajibResep: true,
        lemariKhususNpp: true,
        satuanDasar: 'Tablet',
        hargaJualDasar: 1800,
        hargaBeliReferensi: 1100,
        stokMinimal: 10,
        statusReturPbf: StatusReturPbf.tidakBisa,
        lokasiRak: 'Lemari NPP - Laci 1',
        kategoriTerapi: 'Psikotropika Golongan IV',
        catatan: 'Data contoh dummy Psikotropika (lemari NPP terkunci).',
        createdAt: nowIso,
        updatedAt: nowIso,
      ),
      satuanList: <SatuanObat>[
        SatuanObat(
          id: _uuid.v4(),
          obatId: psiId,
          namaSatuan: 'Tablet',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 1800,
          isSatuanJualDefault: true,
        ),
      ],
      seedBatches: (dasar, _) async {
        final batch = await _stokRepository.catatStokMasuk(
          obatId: psiId,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'DUM-DZP-01',
          tanggalEdInput: edOffset(400),
          satuan: dasar,
          qtyInput: 30,
          hargaBeliSatuanInput: 1100,
          noDokumenRef: 'SP-PSI-DUM-01',
          sumberAtauTujuan: 'Stok Awal Dummy (PBF Contoh Negara)',
          waktuMutasiOverride: now.subtract(const Duration(days: 12)),
        );
        await _stokRepository.catatMutasiBatchSpesifik(
          obatId: psiId,
          batchId: batch.batch.id,
          jenisMutasi: JenisMutasi.karantinaMasuk,
          satuan: dasar,
          qtyInput: 5,
          noDokumenRef: 'KAR-DUM-01',
          catatan: 'Blister penyok saat pengecekan (simulasi karantina).',
          waktuMutasiOverride: now.subtract(const Duration(days: 2)),
        );
      },
    );

    // 6. Rantai Dingin Kulkas 2-8 C + tidak bisa retur + stok menipis & kritis.
    final insId = _uuid.v4();
    await ensureObat(
      legacySku: 'OBT-9006',
      obat: Obat(
        id: insId,
        kodeSku: 'DUM-0006',
        namaObat: 'Insulin Glargine 100 IU/mL Pen (Dummy)',
        zatAktif: 'Insulin Glargine',
        bentukSediaan: 'Pen Injeksi',
        kekuatan: '100 IU/mL (3 mL)',
        golonganObat: GolonganObat.keras,
        jenisSp: JenisSp.reguler,
        wajibResep: true,
        isLasa: true,
        lemariKhususNpp: false,
        kondisiSuhu: KondisiSuhu.dinginKulkas,
        satuanDasar: 'Pen',
        hargaJualDasar: 185000,
        hargaBeliReferensi: 155000,
        stokMinimal: 5,
        statusReturPbf: StatusReturPbf.tidakBisa,
        lokasiRak: 'Kulkas Farmasi - Rak Tengah',
        kategoriTerapi: 'Antidiabetik Parenteral',
        catatan: 'Data contoh dummy Cold Chain 2-8 C.',
        createdAt: nowIso,
        updatedAt: nowIso,
      ),
      satuanList: <SatuanObat>[
        SatuanObat(
          id: _uuid.v4(),
          obatId: insId,
          namaSatuan: 'Pen',
          faktorKeDasar: 1,
          isSatuanDasar: true,
          hargaJual: 185000,
          barcode: '8990000009061',
          isSatuanJualDefault: true,
          isSatuanBeliDefault: true,
        ),
      ],
      seedBatches: (dasar, _) async {
        await _stokRepository.catatStokMasuk(
          obatId: insId,
          jenisMutasi: JenisMutasi.saldoAwal,
          nomorBatch: 'DUM-INS-01',
          tanggalEdInput: edOffset(25),
          satuan: dasar,
          qtyInput: 4,
          hargaBeliSatuanInput: 155000,
          noDokumenRef: 'FAK-DUM-CCP-01',
          sumberAtauTujuan: 'Stok Awal Dummy (PBF Contoh Cold Chain)',
          waktuMutasiOverride: now.subtract(const Duration(days: 7)),
        );
      },
    );

    return insertedCount;
  }
}
