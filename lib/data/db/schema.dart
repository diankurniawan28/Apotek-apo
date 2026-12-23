const String kTriggerMutasiStokNoUpdate = '''
  CREATE TRIGGER IF NOT EXISTS trg_mutasi_stok_no_update
  BEFORE UPDATE ON mutasi_stok
  BEGIN
    SELECT RAISE(ABORT, 'mutasi_stok bersifat append-only: UPDATE dilarang.');
  END
''';

const String kTriggerTransaksiImmutableFields = '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_immutable_fields
  BEFORE UPDATE ON transaksi
  WHEN OLD.id IS NOT NEW.id
    OR OLD.nomor_nota IS NOT NEW.nomor_nota
    OR OLD.waktu_transaksi IS NOT NEW.waktu_transaksi
    OR OLD.subtotal IS NOT NEW.subtotal
    OR OLD.diskon_nota IS NOT NEW.diskon_nota
    OR OLD.pajak_nominal IS NOT NEW.pajak_nominal
    OR OLD.pembulatan_nominal IS NOT NEW.pembulatan_nominal
    OR OLD.total_bayar IS NOT NEW.total_bayar
    OR OLD.metode_bayar IS NOT NEW.metode_bayar
    OR OLD.nominal_diterima IS NOT NEW.nominal_diterima
    OR OLD.kembalian IS NOT NEW.kembalian
    OR OLD.referensi_pembayaran IS NOT NEW.referensi_pembayaran
    OR OLD.nama_kasir IS NOT NEW.nama_kasir
    OR OLD.catatan IS NOT NEW.catatan
    OR OLD.created_at IS NOT NEW.created_at
  BEGIN
    SELECT RAISE(ABORT, 'kolom finansial dan identitas transaksi tidak boleh diubah: hanya status/alasan pembatalan yang diizinkan.');
  END
''';

const String kTriggerTransaksiImmutableFieldsV5 = '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_immutable_fields
  BEFORE UPDATE ON transaksi
  WHEN OLD.status_transaksi IN ('dibatalkan', 'retur_penuh')
    OR (
      OLD.status_transaksi = 'retur_sebagian'
      AND NEW.status_transaksi NOT IN ('retur_sebagian', 'retur_penuh')
    )
    OR (
      NEW.status_transaksi = 'dibatalkan'
      AND (
        OLD.status_transaksi != 'selesai'
        OR NEW.dibatalkan_pada IS NULL
        OR length(trim(COALESCE(NEW.alasan_batal, ''))) = 0
      )
    )
    OR (
      NEW.status_transaksi != 'dibatalkan'
      AND (
        OLD.dibatalkan_pada IS NOT NEW.dibatalkan_pada
        OR OLD.alasan_batal IS NOT NEW.alasan_batal
        OR OLD.dibatalkan_oleh IS NOT NEW.dibatalkan_oleh
      )
    )
    OR OLD.id IS NOT NEW.id
    OR OLD.nomor_nota IS NOT NEW.nomor_nota
    OR OLD.waktu_transaksi IS NOT NEW.waktu_transaksi
    OR OLD.subtotal IS NOT NEW.subtotal
    OR OLD.diskon_nota IS NOT NEW.diskon_nota
    OR OLD.pajak_nominal IS NOT NEW.pajak_nominal
    OR OLD.pembulatan_nominal IS NOT NEW.pembulatan_nominal
    OR OLD.total_bayar IS NOT NEW.total_bayar
    OR OLD.metode_bayar IS NOT NEW.metode_bayar
    OR OLD.nominal_diterima IS NOT NEW.nominal_diterima
    OR OLD.kembalian IS NOT NEW.kembalian
    OR OLD.referensi_pembayaran IS NOT NEW.referensi_pembayaran
    OR OLD.nama_kasir IS NOT NEW.nama_kasir
    OR OLD.catatan IS NOT NEW.catatan
    OR OLD.created_at IS NOT NEW.created_at
    OR OLD.source_device_id IS NOT NEW.source_device_id
    OR OLD.synced_at IS NOT NEW.synced_at
  BEGIN
    SELECT RAISE(ABORT, 'kolom finansial dan identitas transaksi tidak boleh diubah: hanya transisi status sah yang diizinkan.');
  END
''';

const String kTriggerTransaksiItemNoUpdate = '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_item_no_update
  BEFORE UPDATE ON transaksi_item
  BEGIN
    SELECT RAISE(ABORT, 'transaksi_item bersifat append-only: UPDATE dilarang.');
  END
''';

const String kTriggerTransaksiItemBatchNoUpdate = '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_item_batch_no_update
  BEFORE UPDATE ON transaksi_item_batch
  BEGIN
    SELECT RAISE(ABORT, 'transaksi_item_batch bersifat append-only: UPDATE dilarang.');
  END
''';

const String kTriggerReturPenjualanNoUpdate = '''
  CREATE TRIGGER IF NOT EXISTS trg_retur_penjualan_no_update
  BEFORE UPDATE ON retur_penjualan
  BEGIN
    SELECT RAISE(ABORT, 'retur_penjualan bersifat append-only: UPDATE dilarang.');
  END
''';

const String kTriggerReturPenjualanItemNoUpdate = '''
  CREATE TRIGGER IF NOT EXISTS trg_retur_penjualan_item_no_update
  BEFORE UPDATE ON retur_penjualan_item
  BEGIN
    SELECT RAISE(ABORT, 'retur_penjualan_item bersifat append-only: UPDATE dilarang.');
  END
''';

const String kTriggerPembelianImmutablePosted = '''
  CREATE TRIGGER IF NOT EXISTS trg_pembelian_immutable_posted
  BEFORE UPDATE ON pembelian
  WHEN OLD.status_faktur = 'dibatalkan'
    OR (
      OLD.status_faktur = 'diposting'
      AND (
        NEW.status_faktur != 'dibatalkan'
        OR NEW.dibatalkan_pada IS NULL
        OR length(trim(COALESCE(NEW.alasan_batal, ''))) = 0
        OR OLD.id IS NOT NEW.id
        OR OLD.nomor_penerimaan IS NOT NEW.nomor_penerimaan
        OR OLD.nomor_faktur IS NOT NEW.nomor_faktur
        OR OLD.supplier_id IS NOT NEW.supplier_id
        OR OLD.surat_pesanan_id IS NOT NEW.surat_pesanan_id
        OR OLD.nomor_sp_referensi IS NOT NEW.nomor_sp_referensi
        OR OLD.tanggal_faktur IS NOT NEW.tanggal_faktur
        OR OLD.tanggal_terima IS NOT NEW.tanggal_terima
        OR OLD.metode_pembayaran IS NOT NEW.metode_pembayaran
        OR OLD.tanggal_jatuh_tempo IS NOT NEW.tanggal_jatuh_tempo
        OR OLD.status_pembayaran IS NOT NEW.status_pembayaran
        OR OLD.subtotal_bruto IS NOT NEW.subtotal_bruto
        OR OLD.total_diskon_item IS NOT NEW.total_diskon_item
        OR OLD.diskon_faktur IS NOT NEW.diskon_faktur
        OR OLD.total_ppn_masukan IS NOT NEW.total_ppn_masukan
        OR OLD.total_faktur IS NOT NEW.total_faktur
        OR OLD.petugas_penerima IS NOT NEW.petugas_penerima
        OR OLD.nama_apoteker_verifikasi IS NOT NEW.nama_apoteker_verifikasi
        OR OLD.nomor_sipa_verifikasi IS NOT NEW.nomor_sipa_verifikasi
        OR OLD.ada_item_ccp IS NOT NEW.ada_item_ccp
        OR OLD.suhu_terima_c_sepuluh IS NOT NEW.suhu_terima_c_sepuluh
        OR OLD.kondisi_coolbox_icepack IS NOT NEW.kondisi_coolbox_icepack
        OR OLD.status_vvm IS NOT NEW.status_vvm
        OR OLD.verifikasi_fisik_sesuai IS NOT NEW.verifikasi_fisik_sesuai
        OR OLD.catatan IS NOT NEW.catatan
        OR OLD.diposting_pada IS NOT NEW.diposting_pada
        OR OLD.created_at IS NOT NEW.created_at
      )
    )
  BEGIN
    SELECT RAISE(ABORT, 'faktur pembelian yang sudah diposting atau dibatalkan bersifat immutable.');
  END
''';

const String kTriggerPembelianImmutablePostedV5 = '''
  CREATE TRIGGER IF NOT EXISTS trg_pembelian_immutable_posted
  BEFORE UPDATE ON pembelian
  WHEN OLD.status_faktur = 'dibatalkan'
    OR (
      OLD.status_faktur = 'diposting'
      AND (
        OLD.id IS NOT NEW.id
        OR OLD.nomor_penerimaan IS NOT NEW.nomor_penerimaan
        OR OLD.nomor_faktur IS NOT NEW.nomor_faktur
        OR OLD.supplier_id IS NOT NEW.supplier_id
        OR OLD.surat_pesanan_id IS NOT NEW.surat_pesanan_id
        OR OLD.nomor_sp_referensi IS NOT NEW.nomor_sp_referensi
        OR OLD.tanggal_faktur IS NOT NEW.tanggal_faktur
        OR OLD.tanggal_terima IS NOT NEW.tanggal_terima
        OR OLD.metode_pembayaran IS NOT NEW.metode_pembayaran
        OR OLD.tanggal_jatuh_tempo IS NOT NEW.tanggal_jatuh_tempo
        OR OLD.subtotal_bruto IS NOT NEW.subtotal_bruto
        OR OLD.total_diskon_item IS NOT NEW.total_diskon_item
        OR OLD.diskon_faktur IS NOT NEW.diskon_faktur
        OR OLD.total_ppn_masukan IS NOT NEW.total_ppn_masukan
        OR OLD.total_faktur IS NOT NEW.total_faktur
        OR OLD.petugas_penerima IS NOT NEW.petugas_penerima
        OR OLD.nama_apoteker_verifikasi IS NOT NEW.nama_apoteker_verifikasi
        OR OLD.nomor_sipa_verifikasi IS NOT NEW.nomor_sipa_verifikasi
        OR OLD.ada_item_ccp IS NOT NEW.ada_item_ccp
        OR OLD.suhu_terima_c_sepuluh IS NOT NEW.suhu_terima_c_sepuluh
        OR OLD.suhu_terima_kulkas_c_sepuluh IS NOT NEW.suhu_terima_kulkas_c_sepuluh
        OR OLD.suhu_terima_beku_c_sepuluh IS NOT NEW.suhu_terima_beku_c_sepuluh
        OR OLD.kondisi_coolbox_icepack IS NOT NEW.kondisi_coolbox_icepack
        OR OLD.status_vvm IS NOT NEW.status_vvm
        OR OLD.kondisi_vvm_kontainer IS NOT NEW.kondisi_vvm_kontainer
        OR OLD.verifikasi_fisik_sesuai IS NOT NEW.verifikasi_fisik_sesuai
        OR OLD.catatan IS NOT NEW.catatan
        OR OLD.diposting_pada IS NOT NEW.diposting_pada
        OR OLD.created_at IS NOT NEW.created_at
        OR OLD.source_device_id IS NOT NEW.source_device_id
        OR OLD.synced_at IS NOT NEW.synced_at
        OR NOT (
          (
            NEW.status_faktur = 'dibatalkan'
            AND NEW.dibatalkan_pada IS NOT NULL
            AND length(trim(COALESCE(NEW.alasan_batal, ''))) > 0
            AND OLD.status_pembayaran IS NEW.status_pembayaran
            AND OLD.tanggal_lunas IS NEW.tanggal_lunas
            AND OLD.catatan_pelunasan IS NEW.catatan_pelunasan
          )
          OR (
            NEW.status_faktur = 'diposting'
            AND OLD.status_pembayaran = 'belum_lunas'
            AND NEW.status_pembayaran = 'lunas'
            AND NEW.tanggal_lunas IS NOT NULL
            AND length(trim(NEW.tanggal_lunas)) > 0
            AND OLD.dibatalkan_pada IS NEW.dibatalkan_pada
            AND OLD.alasan_batal IS NEW.alasan_batal
            AND OLD.dibatalkan_oleh IS NEW.dibatalkan_oleh
          )
        )
      )
    )
  BEGIN
    SELECT RAISE(ABORT, 'faktur pembelian yang sudah diposting atau dibatalkan bersifat immutable kecuali reversal sah atau pelunasan faktur tempo.');
  END
''';

const String kTriggerPembelianItemImmutablePosted = '''
  CREATE TRIGGER IF NOT EXISTS trg_pembelian_item_immutable_posted
  BEFORE UPDATE ON pembelian_item
  WHEN (SELECT status_faktur FROM pembelian WHERE id = OLD.pembelian_id) = 'dibatalkan'
    OR (
      (SELECT status_faktur FROM pembelian WHERE id = OLD.pembelian_id) = 'diposting'
      AND (
        OLD.mutasi_reversal_id IS NOT NULL
        OR NEW.mutasi_reversal_id IS NULL
        OR OLD.id IS NOT NEW.id
        OR OLD.pembelian_id IS NOT NEW.pembelian_id
        OR OLD.surat_pesanan_item_id IS NOT NEW.surat_pesanan_item_id
        OR OLD.obat_id IS NOT NEW.obat_id
        OR OLD.satuan_id IS NOT NEW.satuan_id
        OR OLD.nama_obat_snapshot IS NOT NEW.nama_obat_snapshot
        OR OLD.bentuk_sediaan_snapshot IS NOT NEW.bentuk_sediaan_snapshot
        OR OLD.kekuatan_snapshot IS NOT NEW.kekuatan_snapshot
        OR OLD.satuan_nama_snapshot IS NOT NEW.satuan_nama_snapshot
        OR OLD.faktor_konversi IS NOT NEW.faktor_konversi
        OR OLD.nomor_batch IS NOT NEW.nomor_batch
        OR OLD.tanggal_ed IS NOT NEW.tanggal_ed
        OR OLD.qty_beli_input IS NOT NEW.qty_beli_input
        OR OLD.qty_bonus_input IS NOT NEW.qty_bonus_input
        OR OLD.qty_total_dasar IS NOT NEW.qty_total_dasar
        OR OLD.harga_beli_satuan IS NOT NEW.harga_beli_satuan
        OR OLD.diskon_item IS NOT NEW.diskon_item
        OR OLD.ppn_masukan_item IS NOT NEW.ppn_masukan_item
        OR OLD.total_biaya_item IS NOT NEW.total_biaya_item
        OR OLD.hpp_satuan_dasar IS NOT NEW.hpp_satuan_dasar
        OR OLD.batch_id IS NOT NEW.batch_id
        OR OLD.mutasi_stok_id IS NOT NEW.mutasi_stok_id
        OR OLD.konfirmasi_ed_dekat IS NOT NEW.konfirmasi_ed_dekat
        OR OLD.catatan IS NOT NEW.catatan
      )
    )
  BEGIN
    SELECT RAISE(ABORT, 'pembelian_item non-draft bersifat immutable kecuali pengisian mutasi_reversal_id.');
  END
''';

const String kTriggerPembelianItemImmutablePostedV5 = '''
  CREATE TRIGGER IF NOT EXISTS trg_pembelian_item_immutable_posted
  BEFORE UPDATE ON pembelian_item
  WHEN (SELECT status_faktur FROM pembelian WHERE id = OLD.pembelian_id) = 'dibatalkan'
    OR (
      (SELECT status_faktur FROM pembelian WHERE id = OLD.pembelian_id) = 'diposting'
      AND (
        OLD.mutasi_reversal_id IS NOT NULL
        OR NEW.mutasi_reversal_id IS NULL
        OR OLD.id IS NOT NEW.id
        OR OLD.pembelian_id IS NOT NEW.pembelian_id
        OR OLD.surat_pesanan_item_id IS NOT NEW.surat_pesanan_item_id
        OR OLD.obat_id IS NOT NEW.obat_id
        OR OLD.satuan_id IS NOT NEW.satuan_id
        OR OLD.nama_obat_snapshot IS NOT NEW.nama_obat_snapshot
        OR OLD.bentuk_sediaan_snapshot IS NOT NEW.bentuk_sediaan_snapshot
        OR OLD.kekuatan_snapshot IS NOT NEW.kekuatan_snapshot
        OR OLD.satuan_nama_snapshot IS NOT NEW.satuan_nama_snapshot
        OR OLD.faktor_konversi IS NOT NEW.faktor_konversi
        OR OLD.nomor_batch IS NOT NEW.nomor_batch
        OR OLD.tanggal_ed IS NOT NEW.tanggal_ed
        OR OLD.qty_beli_input IS NOT NEW.qty_beli_input
        OR OLD.qty_bonus_input IS NOT NEW.qty_bonus_input
        OR OLD.qty_total_dasar IS NOT NEW.qty_total_dasar
        OR OLD.harga_beli_satuan IS NOT NEW.harga_beli_satuan
        OR OLD.diskon_item IS NOT NEW.diskon_item
        OR OLD.ppn_masukan_item IS NOT NEW.ppn_masukan_item
        OR OLD.total_biaya_item IS NOT NEW.total_biaya_item
        OR OLD.hpp_satuan_dasar IS NOT NEW.hpp_satuan_dasar
        OR OLD.batch_id IS NOT NEW.batch_id
        OR OLD.mutasi_stok_id IS NOT NEW.mutasi_stok_id
        OR OLD.konfirmasi_ed_dekat IS NOT NEW.konfirmasi_ed_dekat
        OR OLD.catatan IS NOT NEW.catatan
        OR OLD.urutan_baris IS NOT NEW.urutan_baris
      )
    )
  BEGIN
    SELECT RAISE(ABORT, 'pembelian_item non-draft bersifat immutable kecuali pengisian mutasi_reversal_id.');
  END
''';

const String kTriggerStokOpnameImmutableNonDraft = '''
  CREATE TRIGGER IF NOT EXISTS trg_stok_opname_immutable_non_draft
  BEFORE UPDATE ON stok_opname
  WHEN OLD.status_opname != 'draft'
  BEGIN
    SELECT RAISE(ABORT, 'stok_opname yang sudah final atau dibatalkan bersifat immutable.');
  END
''';

const String kTriggerStokOpnameItemNoUpdateNonDraft = '''
  CREATE TRIGGER IF NOT EXISTS trg_stok_opname_item_no_update_non_draft
  BEFORE UPDATE ON stok_opname_item
  WHEN (SELECT status_opname FROM stok_opname WHERE id = OLD.stok_opname_id) != 'draft'
  BEGIN
    SELECT RAISE(ABORT, 'stok_opname_item non-draft bersifat immutable: UPDATE dilarang.');
  END
''';

const String kDefaultFooterStruk =
    'Obat yang sudah dibeli tidak dapat ditukar/dikembalikan.\n'
    'Simpan obat sesuai petunjuk. Semoga lekas sembuh.';

const List<String> kSchemaV1Statements = <String>[
  '''
  CREATE TABLE obat (
    id TEXT PRIMARY KEY,
    kode_sku TEXT NOT NULL UNIQUE,
    nama_obat TEXT NOT NULL CHECK (length(trim(nama_obat)) > 0),
    zat_aktif TEXT,
    bentuk_sediaan TEXT,
    kekuatan TEXT,
    golongan_obat TEXT NOT NULL CHECK (golongan_obat IN (
      'bebas', 'bebas_terbatas', 'keras', 'psikotropika', 'narkotika',
      'jamu', 'oht', 'fitofarmaka', 'suplemen_kesehatan',
      'alkes_bmhp', 'kosmetik_pkrt', 'lainnya'
    )),
    jenis_sp TEXT NOT NULL CHECK (jenis_sp IN (
      'reguler', 'prekursor', 'oot', 'psikotropika', 'narkotika'
    )),
    wajib_resep INTEGER NOT NULL CHECK (wajib_resep IN (0, 1)),
    is_owa INTEGER NOT NULL DEFAULT 0 CHECK (is_owa IN (0, 1)),
    batas_maks_owa INTEGER CHECK (batas_maks_owa IS NULL OR batas_maks_owa > 0),
    is_lasa INTEGER NOT NULL DEFAULT 0 CHECK (is_lasa IN (0, 1)),
    lemari_khusus_npp INTEGER NOT NULL DEFAULT 0 CHECK (lemari_khusus_npp IN (0, 1)),
    kondisi_suhu TEXT NOT NULL DEFAULT 'suhu_ruang' CHECK (kondisi_suhu IN (
      'suhu_ruang', 'sejuk', 'dingin_kulkas', 'beku'
    )),
    satuan_dasar TEXT NOT NULL CHECK (length(trim(satuan_dasar)) > 0),
    harga_jual_dasar INTEGER NOT NULL DEFAULT 0 CHECK (harga_jual_dasar >= 0),
    harga_beli_referensi INTEGER NOT NULL DEFAULT 0 CHECK (harga_beli_referensi >= 0),
    stok_minimal INTEGER NOT NULL DEFAULT 0 CHECK (stok_minimal >= 0),
    status_retur_pbf TEXT NOT NULL DEFAULT 'bebas' CHECK (status_retur_pbf IN (
      'bebas', 'tidak_bisa', 'batas_hari'
    )),
    batas_retur_ed_hari INTEGER CHECK (batas_retur_ed_hari IS NULL OR batas_retur_ed_hari > 0),
    lokasi_rak TEXT,
    kategori_terapi TEXT,
    nie_bpom TEXT,
    pabrik_prinsipal TEXT,
    indikasi TEXT,
    catatan TEXT,
    status_dijual INTEGER NOT NULL DEFAULT 1 CHECK (status_dijual IN (0, 1)),
    is_aktif INTEGER NOT NULL DEFAULT 1 CHECK (is_aktif IN (0, 1)),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    CHECK (
      golongan_obat NOT IN ('narkotika', 'psikotropika')
      OR (wajib_resep = 1 AND lemari_khusus_npp = 1 AND jenis_sp = golongan_obat AND is_owa = 0)
    )
  )
  ''',
  '''
  CREATE TABLE satuan_obat (
    id TEXT PRIMARY KEY,
    obat_id TEXT NOT NULL REFERENCES obat(id),
    nama_satuan TEXT NOT NULL CHECK (length(trim(nama_satuan)) > 0),
    faktor_ke_dasar INTEGER NOT NULL CHECK (faktor_ke_dasar >= 1),
    is_satuan_dasar INTEGER NOT NULL DEFAULT 0 CHECK (is_satuan_dasar IN (0, 1)),
    harga_jual INTEGER NOT NULL DEFAULT 0 CHECK (harga_jual >= 0),
    barcode TEXT,
    is_satuan_jual_default INTEGER NOT NULL DEFAULT 0 CHECK (is_satuan_jual_default IN (0, 1)),
    is_satuan_beli_default INTEGER NOT NULL DEFAULT 0 CHECK (is_satuan_beli_default IN (0, 1)),
    UNIQUE (obat_id, nama_satuan),
    CHECK (is_satuan_dasar = 0 OR faktor_ke_dasar = 1)
  )
  ''',
  '''
  CREATE UNIQUE INDEX idx_satuan_obat_barcode_unique
  ON satuan_obat(barcode)
  WHERE barcode IS NOT NULL AND length(trim(barcode)) > 0
  ''',
  '''
  CREATE UNIQUE INDEX idx_satuan_obat_single_dasar
  ON satuan_obat(obat_id)
  WHERE is_satuan_dasar = 1
  ''',
  '''
  CREATE TABLE batch_obat (
    id TEXT PRIMARY KEY,
    obat_id TEXT NOT NULL REFERENCES obat(id),
    nomor_batch TEXT NOT NULL CHECK (length(trim(nomor_batch)) > 0),
    tanggal_ed TEXT NOT NULL CHECK (length(tanggal_ed) = 10),
    tanggal_masuk TEXT NOT NULL,
    harga_beli_satuan_dasar INTEGER NOT NULL DEFAULT 0 CHECK (harga_beli_satuan_dasar >= 0),
    status_batch TEXT NOT NULL DEFAULT 'aktif' CHECK (status_batch IN (
      'aktif', 'karantina', 'dimusnahkan'
    )),
    created_at TEXT NOT NULL,
    UNIQUE (obat_id, nomor_batch, tanggal_ed)
  )
  ''',
  '''
  CREATE INDEX idx_batch_obat_fefo
  ON batch_obat(obat_id, status_batch, tanggal_ed, tanggal_masuk, nomor_batch, id)
  ''',
  '''
  CREATE TABLE mutasi_stok (
    id TEXT PRIMARY KEY,
    waktu_mutasi TEXT NOT NULL,
    obat_id TEXT NOT NULL REFERENCES obat(id),
    batch_id TEXT NOT NULL REFERENCES batch_obat(id),
    nomor_batch_snapshot TEXT NOT NULL,
    tanggal_ed_snapshot TEXT NOT NULL,
    jenis_mutasi TEXT NOT NULL CHECK (jenis_mutasi IN (
      'saldo_awal',
      'pembelian_pbf',
      'penyesuaian_opname_masuk',
      'batal_transaksi_masuk',
      'penjualan_dispensing',
      'pemakaian_racikan',
      'retur_pbf',
      'penyesuaian_opname_keluar',
      'penarikan_recall',
      'karantina_masuk',
      'pemakaian_internal',
      'retur_pelanggan_karantina',
      'pemusnahan'
    )),
    qty_masuk INTEGER NOT NULL DEFAULT 0 CHECK (qty_masuk >= 0),
    qty_keluar INTEGER NOT NULL DEFAULT 0 CHECK (qty_keluar >= 0),
    efek_stok_aktif INTEGER NOT NULL,
    efek_stok_karantina INTEGER NOT NULL,
    satuan_input TEXT NOT NULL,
    qty_input INTEGER NOT NULL CHECK (qty_input > 0),
    faktor_konversi_input INTEGER NOT NULL CHECK (faktor_konversi_input >= 1),
    harga_satuan_dasar INTEGER NOT NULL DEFAULT 0 CHECK (harga_satuan_dasar >= 0),
    saldo_akhir_batch INTEGER NOT NULL CHECK (saldo_akhir_batch >= 0),
    saldo_akhir_obat INTEGER NOT NULL CHECK (saldo_akhir_obat >= 0),
    jenis_ref TEXT,
    no_dokumen_ref TEXT,
    sumber_atau_tujuan TEXT,
    petugas TEXT NOT NULL DEFAULT 'Owner',
    catatan TEXT
  )
  ''',
  '''
  CREATE INDEX idx_mutasi_stok_obat_waktu
  ON mutasi_stok(obat_id, waktu_mutasi DESC)
  ''',
  '''
  CREATE INDEX idx_mutasi_stok_batch
  ON mutasi_stok(batch_id, waktu_mutasi DESC)
  ''',
  kTriggerMutasiStokNoUpdate,
  '''
  CREATE TRIGGER trg_mutasi_stok_no_delete
  BEFORE DELETE ON mutasi_stok
  BEGIN
    SELECT RAISE(ABORT, 'mutasi_stok bersifat append-only: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TRIGGER trg_obat_no_delete
  BEFORE DELETE ON obat
  BEGIN
    SELECT RAISE(ABORT, 'obat tidak boleh di-hard-delete: gunakan soft-archive is_aktif=0.');
  END
  ''',
];

const List<String> kSchemaV2Statements = <String>[
  '''
  CREATE TABLE IF NOT EXISTS pengaturan_apotek (
    id TEXT PRIMARY KEY CHECK (id = 'default'),
    nama_apotek TEXT NOT NULL DEFAULT 'Apotek Pribadi',
    alamat_apotek TEXT,
    telepon_apotek TEXT,
    nomor_sia TEXT,
    nama_apoteker TEXT,
    nomor_sipa TEXT,
    footer_struk TEXT NOT NULL DEFAULT 'Obat yang sudah dibeli tidak dapat ditukar/dikembalikan.
Simpan obat sesuai petunjuk. Semoga lekas sembuh.',
    lebar_kertas_mm INTEGER NOT NULL DEFAULT 58 CHECK (lebar_kertas_mm IN (58, 80)),
    tampilkan_batch_ed_struk INTEGER NOT NULL DEFAULT 0 CHECK (tampilkan_batch_ed_struk IN (0, 1)),
    nama_kasir_default TEXT NOT NULL DEFAULT 'Owner',
    printer_mac_address TEXT,
    printer_nama TEXT,
    mode_pkp INTEGER NOT NULL DEFAULT 0 CHECK (mode_pkp IN (0, 1)),
    pembulatan_tunai_kelipatan INTEGER NOT NULL DEFAULT 0 CHECK (pembulatan_tunai_kelipatan IN (0, 100, 500)),
    ambang_materialitas_persen INTEGER NOT NULL DEFAULT 2 CHECK (ambang_materialitas_persen BETWEEN 1 AND 100),
    updated_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE TABLE IF NOT EXISTS transaksi (
    id TEXT PRIMARY KEY,
    nomor_nota TEXT NOT NULL UNIQUE,
    waktu_transaksi TEXT NOT NULL,
    status_transaksi TEXT NOT NULL DEFAULT 'selesai' CHECK (status_transaksi IN (
      'selesai', 'dibatalkan', 'retur_sebagian', 'retur_penuh'
    )),
    subtotal INTEGER NOT NULL CHECK (subtotal >= 0),
    diskon_nota INTEGER NOT NULL DEFAULT 0 CHECK (diskon_nota >= 0 AND diskon_nota <= subtotal),
    pajak_nominal INTEGER NOT NULL DEFAULT 0 CHECK (pajak_nominal >= 0),
    pembulatan_nominal INTEGER NOT NULL DEFAULT 0,
    total_bayar INTEGER NOT NULL CHECK (total_bayar >= 0),
    metode_bayar TEXT NOT NULL CHECK (metode_bayar IN ('tunai', 'transfer', 'qris', 'tempo')),
    status_bayar TEXT NOT NULL DEFAULT 'lunas' CHECK (status_bayar IN ('belum_lunas', 'lunas', 'void', 'retur_sebagian')),
    total_tagihan INTEGER NOT NULL DEFAULT 0 CHECK (total_tagihan >= 0),
    dibayar_dp INTEGER NOT NULL DEFAULT 0 CHECK (dibayar_dp >= 0),
    sisa_piutang INTEGER NOT NULL DEFAULT 0 CHECK (sisa_piutang >= 0),
    nominal_diterima INTEGER NOT NULL CHECK (nominal_diterima >= 0),
    kembalian INTEGER NOT NULL CHECK (kembalian >= 0),
    referensi_pembayaran TEXT,
    nama_kasir TEXT NOT NULL DEFAULT 'Owner',
    catatan TEXT,
    dibatalkan_pada TEXT,
    alasan_batal TEXT,
    dibatalkan_oleh TEXT,
    created_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_transaksi_waktu
  ON transaksi(waktu_transaksi DESC)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_transaksi_status
  ON transaksi(status_transaksi, waktu_transaksi DESC)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_no_delete
  BEFORE DELETE ON transaksi
  BEGIN
    SELECT RAISE(ABORT, 'transaksi bersifat permanen demi jejak audit: DELETE dilarang.');
  END
  ''',
  kTriggerTransaksiImmutableFields,
  '''
  CREATE TABLE IF NOT EXISTS transaksi_item (
    id TEXT PRIMARY KEY,
    transaksi_id TEXT NOT NULL REFERENCES transaksi(id),
    obat_id TEXT NOT NULL REFERENCES obat(id),
    satuan_id TEXT NOT NULL REFERENCES satuan_obat(id),
    nama_obat_snapshot TEXT NOT NULL,
    bentuk_sediaan_snapshot TEXT,
    kekuatan_snapshot TEXT,
    golongan_obat_snapshot TEXT NOT NULL,
    jenis_sp_snapshot TEXT NOT NULL,
    is_owa_snapshot INTEGER NOT NULL CHECK (is_owa_snapshot IN (0, 1)),
    is_lasa_snapshot INTEGER NOT NULL CHECK (is_lasa_snapshot IN (0, 1)),
    kondisi_suhu_snapshot TEXT NOT NULL,
    satuan_nama_snapshot TEXT NOT NULL,
    faktor_konversi INTEGER NOT NULL CHECK (faktor_konversi >= 1),
    qty_input INTEGER NOT NULL CHECK (qty_input > 0),
    qty_dasar INTEGER NOT NULL CHECK (qty_dasar = qty_input * faktor_konversi),
    harga_satuan INTEGER NOT NULL CHECK (harga_satuan >= 0),
    diskon_item INTEGER NOT NULL DEFAULT 0 CHECK (diskon_item >= 0 AND diskon_item <= qty_input * harga_satuan),
    subtotal_item INTEGER NOT NULL CHECK (subtotal_item = qty_input * harga_satuan - diskon_item)
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_transaksi_item_transaksi
  ON transaksi_item(transaksi_id)
  ''',
  kTriggerTransaksiItemNoUpdate,
  '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_item_no_delete
  BEFORE DELETE ON transaksi_item
  BEGIN
    SELECT RAISE(ABORT, 'transaksi_item bersifat append-only: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS transaksi_item_batch (
    id TEXT PRIMARY KEY,
    transaksi_item_id TEXT NOT NULL REFERENCES transaksi_item(id),
    batch_id TEXT NOT NULL REFERENCES batch_obat(id),
    mutasi_stok_id TEXT NOT NULL REFERENCES mutasi_stok(id),
    nomor_batch_snapshot TEXT NOT NULL,
    tanggal_ed_snapshot TEXT NOT NULL,
    qty_dasar INTEGER NOT NULL CHECK (qty_dasar > 0)
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_transaksi_item_batch_item
  ON transaksi_item_batch(transaksi_item_id)
  ''',
  kTriggerTransaksiItemBatchNoUpdate,
  '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_item_batch_no_delete
  BEFORE DELETE ON transaksi_item_batch
  BEGIN
    SELECT RAISE(ABORT, 'transaksi_item_batch bersifat append-only: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS transaksi_info_farmasi (
    id TEXT PRIMARY KEY,
    transaksi_id TEXT NOT NULL UNIQUE REFERENCES transaksi(id),
    resep_id TEXT,
    kategori_kepatuhan TEXT NOT NULL CHECK (kategori_kepatuhan IN (
      'reguler', 'owa', 'prekursor_oot_bt', 'keras_resep', 'npp_oot_keras'
    )),
    no_resep TEXT,
    tanggal_resep TEXT,
    nama_dokter TEXT,
    sip_dokter TEXT,
    nama_pasien TEXT,
    alamat_pasien TEXT,
    no_hp_pasien TEXT,
    usia_pasien TEXT,
    no_identitas_pembeli TEXT,
    verifikasi_resep_asli INTEGER NOT NULL DEFAULT 0 CHECK (verifikasi_resep_asli IN (0, 1)),
    konfirmasi_usia_18_wajar INTEGER NOT NULL DEFAULT 0 CHECK (konfirmasi_usia_18_wajar IN (0, 1)),
    konfirmasi_edukasi_owa INTEGER NOT NULL DEFAULT 0 CHECK (konfirmasi_edukasi_owa IN (0, 1)),
    konfirmasi_cek_lasa INTEGER NOT NULL DEFAULT 0 CHECK (konfirmasi_cek_lasa IN (0, 1)),
    peringatan_rantai_dingin_tampil INTEGER NOT NULL DEFAULT 0 CHECK (peringatan_rantai_dingin_tampil IN (0, 1)),
    catatan_penyerahan TEXT,
    created_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_info_farmasi_no_delete
  BEFORE DELETE ON transaksi_info_farmasi
  BEGIN
    SELECT RAISE(ABORT, 'transaksi_info_farmasi bersifat permanen: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS retur_penjualan (
    id TEXT PRIMARY KEY,
    nomor_retur TEXT NOT NULL UNIQUE,
    transaksi_id TEXT NOT NULL REFERENCES transaksi(id),
    waktu_retur TEXT NOT NULL,
    alasan_retur TEXT NOT NULL CHECK (length(trim(alasan_retur)) > 0),
    total_nilai_retur INTEGER NOT NULL CHECK (total_nilai_retur >= 0),
    petugas TEXT NOT NULL DEFAULT 'Owner',
    catatan TEXT,
    created_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_retur_penjualan_transaksi
  ON retur_penjualan(transaksi_id, waktu_retur DESC)
  ''',
  kTriggerReturPenjualanNoUpdate,
  '''
  CREATE TRIGGER IF NOT EXISTS trg_retur_penjualan_no_delete
  BEFORE DELETE ON retur_penjualan
  BEGIN
    SELECT RAISE(ABORT, 'retur_penjualan bersifat append-only: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS retur_penjualan_item (
    id TEXT PRIMARY KEY,
    retur_penjualan_id TEXT NOT NULL REFERENCES retur_penjualan(id),
    transaksi_item_id TEXT NOT NULL REFERENCES transaksi_item(id),
    batch_id TEXT NOT NULL REFERENCES batch_obat(id),
    mutasi_stok_id TEXT NOT NULL REFERENCES mutasi_stok(id),
    qty_dasar INTEGER NOT NULL CHECK (qty_dasar > 0),
    nilai_retur_item INTEGER NOT NULL CHECK (nilai_retur_item >= 0)
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_retur_penjualan_item_retur
  ON retur_penjualan_item(retur_penjualan_id)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_retur_penjualan_item_tx_item
  ON retur_penjualan_item(transaksi_item_id, batch_id)
  ''',
  kTriggerReturPenjualanItemNoUpdate,
  '''
  CREATE TRIGGER IF NOT EXISTS trg_retur_penjualan_item_no_delete
  BEFORE DELETE ON retur_penjualan_item
  BEGIN
    SELECT RAISE(ABORT, 'retur_penjualan_item bersifat append-only: DELETE dilarang.');
  END
  ''',
];

const List<String> kSchemaV3Statements = <String>[
  '''
  ALTER TABLE transaksi_info_farmasi
  ADD COLUMN item_jumlah_sesuai_resep INTEGER NOT NULL DEFAULT 0
  CHECK (item_jumlah_sesuai_resep IN (0, 1))
  ''',
];

const String kSchemaV4AlterReturMetodeRefund = '''
  ALTER TABLE retur_penjualan
  ADD COLUMN metode_refund TEXT
  CHECK (metode_refund IS NULL OR metode_refund IN ('tunai', 'transfer', 'qris'))
''';

const List<String> kSchemaV4Statements = <String>[
  '''
  CREATE INDEX IF NOT EXISTS idx_retur_penjualan_waktu
  ON retur_penjualan(waktu_retur DESC)
  ''',
  '''
  CREATE TABLE IF NOT EXISTS supplier (
    id TEXT PRIMARY KEY,
    kode_supplier TEXT NOT NULL UNIQUE,
    nama_supplier TEXT NOT NULL CHECK (length(trim(nama_supplier)) > 0),
    jenis_pemasok TEXT NOT NULL CHECK (jenis_pemasok IN (
      'pbf_resmi', 'pbf_narkotika', 'distributor_alkes', 'non_pbf_lainnya'
    )),
    no_izin_pbf TEXT,
    no_sertifikat_cdob TEXT,
    tgl_berlaku_cdob TEXT,
    no_izin_khusus_narkotika TEXT,
    alamat TEXT,
    telepon TEXT,
    nama_sales TEXT,
    npwp TEXT,
    termin_hari_default INTEGER NOT NULL DEFAULT 0 CHECK (termin_hari_default >= 0),
    catatan TEXT,
    is_aktif INTEGER NOT NULL DEFAULT 1 CHECK (is_aktif IN (0, 1)),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_supplier_aktif_nama
  ON supplier(is_aktif, nama_supplier)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_supplier_no_delete
  BEFORE DELETE ON supplier
  BEGIN
    SELECT RAISE(ABORT, 'supplier tidak boleh di-hard-delete: gunakan soft-archive is_aktif=0.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS surat_pesanan (
    id TEXT PRIMARY KEY,
    nomor_sp TEXT NOT NULL UNIQUE,
    jenis_sp TEXT NOT NULL CHECK (jenis_sp IN (
      'reguler', 'prekursor', 'oot', 'psikotropika', 'narkotika'
    )),
    supplier_id TEXT NOT NULL REFERENCES supplier(id),
    tanggal_sp TEXT NOT NULL,
    status_sp TEXT NOT NULL DEFAULT 'draft' CHECK (status_sp IN (
      'draft', 'dikirim', 'parsial', 'selesai', 'dibatalkan'
    )),
    nama_apoteker TEXT,
    nomor_sipa TEXT,
    is_auto_dari_faktur INTEGER NOT NULL DEFAULT 0 CHECK (is_auto_dari_faktur IN (0, 1)),
    catatan TEXT,
    alasan_batal TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_surat_pesanan_supplier_status
  ON surat_pesanan(supplier_id, status_sp, tanggal_sp DESC)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_surat_pesanan_no_delete
  BEFORE DELETE ON surat_pesanan
  BEGIN
    SELECT RAISE(ABORT, 'surat_pesanan bersifat arsip permanen: gunakan status dibatalkan.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS surat_pesanan_item (
    id TEXT PRIMARY KEY,
    surat_pesanan_id TEXT NOT NULL REFERENCES surat_pesanan(id),
    obat_id TEXT NOT NULL REFERENCES obat(id),
    satuan_id TEXT NOT NULL REFERENCES satuan_obat(id),
    nama_obat_snapshot TEXT NOT NULL,
    bentuk_sediaan_snapshot TEXT,
    kekuatan_snapshot TEXT,
    zat_aktif_snapshot TEXT,
    satuan_nama_snapshot TEXT NOT NULL,
    faktor_konversi INTEGER NOT NULL CHECK (faktor_konversi >= 1),
    qty_pesan_input INTEGER NOT NULL CHECK (qty_pesan_input > 0),
    qty_pesan_dasar INTEGER NOT NULL CHECK (qty_pesan_dasar = qty_pesan_input * faktor_konversi),
    qty_diterima_dasar INTEGER NOT NULL DEFAULT 0 CHECK (qty_diterima_dasar >= 0),
    catatan TEXT
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_surat_pesanan_item_sp
  ON surat_pesanan_item(surat_pesanan_id)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_surat_pesanan_item_no_delete_non_draft
  BEFORE DELETE ON surat_pesanan_item
  WHEN (SELECT status_sp FROM surat_pesanan WHERE id = OLD.surat_pesanan_id) != 'draft'
  BEGIN
    SELECT RAISE(ABORT, 'surat_pesanan_item non-draft tidak boleh dihapus.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS pembelian (
    id TEXT PRIMARY KEY,
    nomor_penerimaan TEXT NOT NULL UNIQUE,
    nomor_faktur TEXT NOT NULL CHECK (length(trim(nomor_faktur)) > 0),
    supplier_id TEXT NOT NULL REFERENCES supplier(id),
    surat_pesanan_id TEXT REFERENCES surat_pesanan(id),
    nomor_sp_referensi TEXT,
    tanggal_faktur TEXT NOT NULL,
    tanggal_terima TEXT NOT NULL,
    metode_pembayaran TEXT NOT NULL DEFAULT 'tunai' CHECK (metode_pembayaran IN ('tunai', 'tempo')),
    tanggal_jatuh_tempo TEXT,
    status_pembayaran TEXT NOT NULL DEFAULT 'lunas' CHECK (status_pembayaran IN ('lunas', 'belum_lunas')),
    status_faktur TEXT NOT NULL DEFAULT 'draft' CHECK (status_faktur IN ('draft', 'diposting', 'dibatalkan')),
    subtotal_bruto INTEGER NOT NULL DEFAULT 0 CHECK (subtotal_bruto >= 0),
    total_diskon_item INTEGER NOT NULL DEFAULT 0 CHECK (total_diskon_item >= 0),
    diskon_faktur INTEGER NOT NULL DEFAULT 0 CHECK (diskon_faktur >= 0),
    total_ppn_masukan INTEGER NOT NULL DEFAULT 0 CHECK (total_ppn_masukan >= 0),
    total_faktur INTEGER NOT NULL DEFAULT 0 CHECK (total_faktur >= 0),
    petugas_penerima TEXT NOT NULL DEFAULT 'Owner',
    nama_apoteker_verifikasi TEXT,
    nomor_sipa_verifikasi TEXT,
    ada_item_ccp INTEGER NOT NULL DEFAULT 0 CHECK (ada_item_ccp IN (0, 1)),
    suhu_terima_c_sepuluh INTEGER,
    kondisi_coolbox_icepack TEXT CHECK (kondisi_coolbox_icepack IS NULL OR kondisi_coolbox_icepack IN ('baik', 'bermasalah')),
    status_vvm TEXT CHECK (status_vvm IS NULL OR status_vvm IN ('A', 'B', 'C', 'D')),
    verifikasi_fisik_sesuai INTEGER NOT NULL DEFAULT 0 CHECK (verifikasi_fisik_sesuai IN (0, 1)),
    catatan TEXT,
    diposting_pada TEXT,
    dibatalkan_pada TEXT,
    alasan_batal TEXT,
    dibatalkan_oleh TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE UNIQUE INDEX IF NOT EXISTS idx_pembelian_supplier_faktur_aktif
  ON pembelian(supplier_id, nomor_faktur)
  WHERE status_faktur != 'dibatalkan'
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_pembelian_tanggal
  ON pembelian(tanggal_terima DESC, created_at DESC)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_pembelian_no_delete_non_draft
  BEFORE DELETE ON pembelian
  WHEN OLD.status_faktur != 'draft'
  BEGIN
    SELECT RAISE(ABORT, 'pembelian non-draft tidak boleh dihapus: gunakan pembatalan/reversal.');
  END
  ''',
  kTriggerPembelianImmutablePosted,
  '''
  CREATE TABLE IF NOT EXISTS pembelian_item (
    id TEXT PRIMARY KEY,
    pembelian_id TEXT NOT NULL REFERENCES pembelian(id),
    surat_pesanan_item_id TEXT REFERENCES surat_pesanan_item(id),
    obat_id TEXT NOT NULL REFERENCES obat(id),
    satuan_id TEXT NOT NULL REFERENCES satuan_obat(id),
    nama_obat_snapshot TEXT NOT NULL,
    bentuk_sediaan_snapshot TEXT,
    kekuatan_snapshot TEXT,
    satuan_nama_snapshot TEXT NOT NULL,
    faktor_konversi INTEGER NOT NULL CHECK (faktor_konversi >= 1),
    nomor_batch TEXT NOT NULL CHECK (length(trim(nomor_batch)) > 0),
    tanggal_ed TEXT NOT NULL CHECK (length(tanggal_ed) = 10),
    qty_beli_input INTEGER NOT NULL CHECK (qty_beli_input >= 0),
    qty_bonus_input INTEGER NOT NULL DEFAULT 0 CHECK (qty_bonus_input >= 0),
    qty_total_dasar INTEGER NOT NULL CHECK (qty_total_dasar = (qty_beli_input + qty_bonus_input) * faktor_konversi AND qty_total_dasar > 0),
    harga_beli_satuan INTEGER NOT NULL DEFAULT 0 CHECK (harga_beli_satuan >= 0),
    diskon_item INTEGER NOT NULL DEFAULT 0 CHECK (diskon_item >= 0 AND diskon_item <= qty_beli_input * harga_beli_satuan),
    ppn_masukan_item INTEGER NOT NULL DEFAULT 0 CHECK (ppn_masukan_item >= 0),
    total_biaya_item INTEGER NOT NULL CHECK (total_biaya_item >= 0),
    hpp_satuan_dasar INTEGER NOT NULL DEFAULT 0 CHECK (hpp_satuan_dasar >= 0),
    batch_id TEXT REFERENCES batch_obat(id),
    mutasi_stok_id TEXT REFERENCES mutasi_stok(id),
    mutasi_reversal_id TEXT REFERENCES mutasi_stok(id),
    konfirmasi_ed_dekat INTEGER NOT NULL DEFAULT 0 CHECK (konfirmasi_ed_dekat IN (0, 1)),
    catatan TEXT
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_pembelian_item_pembelian
  ON pembelian_item(pembelian_id)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_pembelian_item_batch
  ON pembelian_item(batch_id)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_pembelian_item_no_delete_non_draft
  BEFORE DELETE ON pembelian_item
  WHEN (SELECT status_faktur FROM pembelian WHERE id = OLD.pembelian_id) != 'draft'
  BEGIN
    SELECT RAISE(ABORT, 'pembelian_item non-draft tidak boleh dihapus.');
  END
  ''',
  kTriggerPembelianItemImmutablePosted,
  '''
  CREATE TABLE IF NOT EXISTS stok_opname (
    id TEXT PRIMARY KEY,
    nomor_ba TEXT NOT NULL UNIQUE,
    mode_opname TEXT NOT NULL CHECK (mode_opname IN (
      'penuh', 'parsial_rak', 'parsial_npp', 'parsial_oot_prekursor', 'parsial_pilih', 'cek_karantina'
    )),
    cakupan_label TEXT NOT NULL,
    tanggal_mulai TEXT NOT NULL,
    tanggal_finalisasi TEXT,
    status_opname TEXT NOT NULL DEFAULT 'draft' CHECK (status_opname IN ('draft', 'final', 'dibatalkan')),
    petugas TEXT NOT NULL DEFAULT 'Owner',
    nama_apoteker TEXT,
    nomor_sipa TEXT,
    ada_selisih_terkendali INTEGER NOT NULL DEFAULT 0 CHECK (ada_selisih_terkendali IN (0, 1)),
    total_item_dihitung INTEGER NOT NULL DEFAULT 0 CHECK (total_item_dihitung >= 0),
    total_item_selisih INTEGER NOT NULL DEFAULT 0 CHECK (total_item_selisih >= 0),
    total_nilai_selisih_masuk INTEGER NOT NULL DEFAULT 0 CHECK (total_nilai_selisih_masuk >= 0),
    total_nilai_selisih_keluar INTEGER NOT NULL DEFAULT 0 CHECK (total_nilai_selisih_keluar >= 0),
    catatan_berita_acara TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_stok_opname_status_tgl
  ON stok_opname(status_opname, tanggal_mulai DESC)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_stok_opname_no_delete_non_draft
  BEFORE DELETE ON stok_opname
  WHEN OLD.status_opname != 'draft'
  BEGIN
    SELECT RAISE(ABORT, 'stok_opname non-draft bersifat permanen: DELETE dilarang.');
  END
  ''',
  kTriggerStokOpnameImmutableNonDraft,
  '''
  CREATE TABLE IF NOT EXISTS stok_opname_item (
    id TEXT PRIMARY KEY,
    stok_opname_id TEXT NOT NULL REFERENCES stok_opname(id),
    obat_id TEXT NOT NULL REFERENCES obat(id),
    batch_id TEXT REFERENCES batch_obat(id),
    is_batch_temuan INTEGER NOT NULL DEFAULT 0 CHECK (is_batch_temuan IN (0, 1)),
    is_cek_karantina INTEGER NOT NULL DEFAULT 0 CHECK (is_cek_karantina IN (0, 1)),
    nama_obat_snapshot TEXT NOT NULL,
    golongan_obat_snapshot TEXT NOT NULL,
    jenis_sp_snapshot TEXT NOT NULL,
    lokasi_rak_snapshot TEXT,
    satuan_dasar_snapshot TEXT NOT NULL,
    nomor_batch_snapshot TEXT NOT NULL,
    tanggal_ed_snapshot TEXT NOT NULL,
    hpp_satuan_dasar INTEGER NOT NULL DEFAULT 0 CHECK (hpp_satuan_dasar >= 0),
    stok_sistem_awal INTEGER NOT NULL CHECK (stok_sistem_awal >= 0),
    stok_sistem_final INTEGER,
    qty_fisik_layak INTEGER NOT NULL DEFAULT 0 CHECK (qty_fisik_layak >= 0),
    qty_fisik_rusak_ed INTEGER NOT NULL DEFAULT 0 CHECK (qty_fisik_rusak_ed >= 0),
    selisih_qty INTEGER NOT NULL DEFAULT 0,
    nilai_selisih INTEGER NOT NULL DEFAULT 0,
    alasan_selisih TEXT,
    hasil_investigasi TEXT,
    mutasi_opname_id TEXT REFERENCES mutasi_stok(id),
    mutasi_karantina_id TEXT REFERENCES mutasi_stok(id)
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_stok_opname_item_so
  ON stok_opname_item(stok_opname_id)
  ''',
  kTriggerStokOpnameItemNoUpdateNonDraft,
  '''
  CREATE TRIGGER IF NOT EXISTS trg_stok_opname_item_no_delete_non_draft
  BEFORE DELETE ON stok_opname_item
  WHEN (SELECT status_opname FROM stok_opname WHERE id = OLD.stok_opname_id) != 'draft'
  BEGIN
    SELECT RAISE(ABORT, 'stok_opname_item non-draft tidak boleh dihapus.');
  END
  ''',
];

const List<String> kSchemaV5BatchRebuildStatements = <String>[
  '''
  CREATE TABLE batch_obat_v5 (
    id TEXT PRIMARY KEY,
    obat_id TEXT NOT NULL REFERENCES obat(id),
    nomor_batch TEXT NOT NULL CHECK (length(trim(nomor_batch)) > 0),
    tanggal_ed TEXT NOT NULL CHECK (length(tanggal_ed) = 10),
    tanggal_masuk TEXT NOT NULL,
    harga_beli_satuan_dasar INTEGER NOT NULL DEFAULT 0 CHECK (harga_beli_satuan_dasar >= 0),
    status_batch TEXT NOT NULL DEFAULT 'aktif' CHECK (status_batch IN (
      'aktif', 'karantina_lot', 'recall', 'dimusnahkan_lot'
    )),
    created_at TEXT NOT NULL,
    UNIQUE (obat_id, nomor_batch, tanggal_ed)
  )
  ''',
  '''
  INSERT INTO batch_obat_v5 (
    id, obat_id, nomor_batch, tanggal_ed, tanggal_masuk,
    harga_beli_satuan_dasar, status_batch, created_at
  )
  SELECT
    id,
    obat_id,
    nomor_batch,
    tanggal_ed,
    tanggal_masuk,
    harga_beli_satuan_dasar,
    CASE status_batch
      WHEN 'karantina' THEN 'karantina_lot'
      WHEN 'dimusnahkan' THEN 'dimusnahkan_lot'
      ELSE status_batch
    END,
    created_at
  FROM batch_obat
  ''',
  'DROP TABLE batch_obat',
  'ALTER TABLE batch_obat_v5 RENAME TO batch_obat',
  '''
  CREATE INDEX IF NOT EXISTS idx_batch_obat_fefo
  ON batch_obat(obat_id, status_batch, tanggal_ed, tanggal_masuk, nomor_batch, id)
  ''',
];

const Map<String, String> kSchemaV5AlterTransaksiInfoColumns = <String, String>{
  'dokter_kontak': 'ALTER TABLE transaksi_info_farmasi ADD COLUMN dokter_kontak TEXT',
  'pasien_identitas_ringkas':
      'ALTER TABLE transaksi_info_farmasi ADD COLUMN pasien_identitas_ringkas TEXT',
  'verifikasi_identitas_18':
      'ALTER TABLE transaksi_info_farmasi ADD COLUMN verifikasi_identitas_18 TEXT',
};

const Map<String, String> kSchemaV5AlterPembelianColumns = <String, String>{
  'suhu_terima_kulkas_c_sepuluh':
      'ALTER TABLE pembelian ADD COLUMN suhu_terima_kulkas_c_sepuluh INTEGER',
  'suhu_terima_beku_c_sepuluh':
      'ALTER TABLE pembelian ADD COLUMN suhu_terima_beku_c_sepuluh INTEGER',
  'kondisi_vvm_kontainer':
      'ALTER TABLE pembelian ADD COLUMN kondisi_vvm_kontainer TEXT',
  'tanggal_lunas': 'ALTER TABLE pembelian ADD COLUMN tanggal_lunas TEXT',
  'catatan_pelunasan':
      'ALTER TABLE pembelian ADD COLUMN catatan_pelunasan TEXT',
};

const List<String> kSchemaV5TriggerStatements = <String>[
  'DROP TRIGGER IF EXISTS trg_transaksi_info_farmasi_no_update',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_info_farmasi_no_update
  BEFORE UPDATE ON transaksi_info_farmasi
  BEGIN
    SELECT RAISE(ABORT, 'transaksi_info_farmasi bersifat permanen: UPDATE dilarang.');
  END
  ''',
  'DROP TRIGGER IF EXISTS trg_transaksi_immutable_fields',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_immutable_fields
  BEFORE UPDATE ON transaksi
  WHEN OLD.status_transaksi IN ('dibatalkan', 'retur_penuh')
    OR (
      OLD.status_transaksi = 'retur_sebagian'
      AND NEW.status_transaksi NOT IN ('retur_sebagian', 'retur_penuh')
    )
    OR (
      NEW.status_transaksi = 'dibatalkan'
      AND (
        OLD.status_transaksi != 'selesai'
        OR NEW.dibatalkan_pada IS NULL
        OR length(trim(COALESCE(NEW.alasan_batal, ''))) = 0
      )
    )
    OR (
      NEW.status_transaksi != 'dibatalkan'
      AND (
        OLD.dibatalkan_pada IS NOT NEW.dibatalkan_pada
        OR OLD.alasan_batal IS NOT NEW.alasan_batal
        OR OLD.dibatalkan_oleh IS NOT NEW.dibatalkan_oleh
      )
    )
    OR OLD.id IS NOT NEW.id
    OR OLD.nomor_nota IS NOT NEW.nomor_nota
    OR OLD.waktu_transaksi IS NOT NEW.waktu_transaksi
    OR OLD.subtotal IS NOT NEW.subtotal
    OR OLD.diskon_nota IS NOT NEW.diskon_nota
    OR OLD.pajak_nominal IS NOT NEW.pajak_nominal
    OR OLD.pembulatan_nominal IS NOT NEW.pembulatan_nominal
    OR OLD.total_bayar IS NOT NEW.total_bayar
    OR OLD.metode_bayar IS NOT NEW.metode_bayar
    OR OLD.nominal_diterima IS NOT NEW.nominal_diterima
    OR OLD.kembalian IS NOT NEW.kembalian
    OR OLD.referensi_pembayaran IS NOT NEW.referensi_pembayaran
    OR OLD.nama_kasir IS NOT NEW.nama_kasir
    OR OLD.catatan IS NOT NEW.catatan
    OR OLD.created_at IS NOT NEW.created_at
  BEGIN
    SELECT RAISE(ABORT, 'kolom finansial dan identitas transaksi tidak boleh diubah: hanya transisi status sah yang diizinkan.');
  END
  ''',
  'DROP TRIGGER IF EXISTS trg_pembelian_immutable_posted',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_pembelian_immutable_posted
  BEFORE UPDATE ON pembelian
  WHEN OLD.status_faktur = 'dibatalkan'
    OR (
      OLD.status_faktur = 'diposting'
      AND (
        OLD.id IS NOT NEW.id
        OR OLD.nomor_penerimaan IS NOT NEW.nomor_penerimaan
        OR OLD.nomor_faktur IS NOT NEW.nomor_faktur
        OR OLD.supplier_id IS NOT NEW.supplier_id
        OR OLD.surat_pesanan_id IS NOT NEW.surat_pesanan_id
        OR OLD.nomor_sp_referensi IS NOT NEW.nomor_sp_referensi
        OR OLD.tanggal_faktur IS NOT NEW.tanggal_faktur
        OR OLD.tanggal_terima IS NOT NEW.tanggal_terima
        OR OLD.metode_pembayaran IS NOT NEW.metode_pembayaran
        OR OLD.tanggal_jatuh_tempo IS NOT NEW.tanggal_jatuh_tempo
        OR OLD.subtotal_bruto IS NOT NEW.subtotal_bruto
        OR OLD.total_diskon_item IS NOT NEW.total_diskon_item
        OR OLD.diskon_faktur IS NOT NEW.diskon_faktur
        OR OLD.total_ppn_masukan IS NOT NEW.total_ppn_masukan
        OR OLD.total_faktur IS NOT NEW.total_faktur
        OR OLD.petugas_penerima IS NOT NEW.petugas_penerima
        OR OLD.nama_apoteker_verifikasi IS NOT NEW.nama_apoteker_verifikasi
        OR OLD.nomor_sipa_verifikasi IS NOT NEW.nomor_sipa_verifikasi
        OR OLD.ada_item_ccp IS NOT NEW.ada_item_ccp
        OR OLD.suhu_terima_c_sepuluh IS NOT NEW.suhu_terima_c_sepuluh
        OR OLD.suhu_terima_kulkas_c_sepuluh IS NOT NEW.suhu_terima_kulkas_c_sepuluh
        OR OLD.suhu_terima_beku_c_sepuluh IS NOT NEW.suhu_terima_beku_c_sepuluh
        OR OLD.kondisi_coolbox_icepack IS NOT NEW.kondisi_coolbox_icepack
        OR OLD.status_vvm IS NOT NEW.status_vvm
        OR OLD.kondisi_vvm_kontainer IS NOT NEW.kondisi_vvm_kontainer
        OR OLD.verifikasi_fisik_sesuai IS NOT NEW.verifikasi_fisik_sesuai
        OR OLD.catatan IS NOT NEW.catatan
        OR OLD.diposting_pada IS NOT NEW.diposting_pada
        OR OLD.created_at IS NOT NEW.created_at
        OR NOT (
          (
            NEW.status_faktur = 'dibatalkan'
            AND NEW.dibatalkan_pada IS NOT NULL
            AND length(trim(COALESCE(NEW.alasan_batal, ''))) > 0
            AND OLD.status_pembayaran IS NEW.status_pembayaran
            AND OLD.tanggal_lunas IS NEW.tanggal_lunas
            AND OLD.catatan_pelunasan IS NEW.catatan_pelunasan
          )
          OR (
            NEW.status_faktur = 'diposting'
            AND OLD.status_pembayaran = 'belum_lunas'
            AND NEW.status_pembayaran = 'lunas'
            AND NEW.tanggal_lunas IS NOT NULL
            AND length(trim(NEW.tanggal_lunas)) > 0
            AND OLD.dibatalkan_pada IS NEW.dibatalkan_pada
            AND OLD.alasan_batal IS NEW.alasan_batal
            AND OLD.dibatalkan_oleh IS NEW.dibatalkan_oleh
          )
        )
      )
    )
  BEGIN
    SELECT RAISE(ABORT, 'faktur pembelian yang sudah diposting atau dibatalkan bersifat immutable kecuali reversal sah atau pelunasan faktur tempo.');
  END
  ''',
];

const List<String> kSchemaV6TablesStatements = <String>[
  '''
  CREATE TABLE IF NOT EXISTS sync_state (
    id TEXT PRIMARY KEY CHECK (id = 'default'),
    device_id TEXT NOT NULL,
    device_code TEXT NOT NULL DEFAULT 'A',
    device_name TEXT NOT NULL DEFAULT 'Perangkat Utama',
    device_role TEXT NOT NULL DEFAULT 'utama' CHECK (device_role IN ('utama', 'pendamping')),
    batasi_terkendali_utama INTEGER NOT NULL DEFAULT 1 CHECK (batasi_terkendali_utama IN (0, 1)),
    server_url TEXT,
    auth_token TEXT,
    last_pulled_seq INTEGER NOT NULL DEFAULT 0 CHECK (last_pulled_seq >= 0),
    last_sync_at TEXT,
    last_sync_status TEXT NOT NULL DEFAULT 'belum_pernah' CHECK (
      last_sync_status IN ('belum_pernah', 'sukses', 'peringatan_konflik', 'gagal')
    ),
    last_sync_error TEXT,
    hlc_last_ms INTEGER NOT NULL DEFAULT 0,
    hlc_counter INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE TABLE IF NOT EXISTS sync_outbox (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    event_id TEXT NOT NULL UNIQUE,
    aggregate_type TEXT NOT NULL,
    aggregate_id TEXT NOT NULL,
    event_type TEXT NOT NULL,
    hlc_timestamp TEXT NOT NULL,
    source_device_id TEXT NOT NULL,
    payload_json TEXT NOT NULL,
    created_at TEXT NOT NULL,
    pushed_at TEXT,
    server_seq INTEGER
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_sync_outbox_pending
  ON sync_outbox(pushed_at, id)
  ''',
  '''
  CREATE TABLE IF NOT EXISTS sync_applied_events (
    event_id TEXT PRIMARY KEY,
    server_seq INTEGER,
    source_device_id TEXT NOT NULL,
    event_type TEXT NOT NULL,
    applied_at TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('applied', 'skipped_self', 'skipped_duplicate', 'gagal'))
  )
  ''',
  '''
  CREATE TABLE IF NOT EXISTS sync_id_alias (
    entity_type TEXT NOT NULL,
    alias_id TEXT NOT NULL,
    canonical_id TEXT NOT NULL,
    created_at TEXT NOT NULL,
    PRIMARY KEY (entity_type, alias_id)
  )
  ''',
  '''
  CREATE TABLE IF NOT EXISTS sync_konflik (
    id TEXT PRIMARY KEY,
    nomor_rekonsiliasi TEXT UNIQUE,
    tipe_konflik TEXT NOT NULL CHECK (tipe_konflik IN (
      'stok_negatif_gabungan',
      'konflik_batch_identik',
      'duplikat_faktur_pbf',
      'konflik_atribut_obat',
      'konflik_barcode',
      'konflik_kode_unik',
      'konflik_status_batch',
      'periode_tertutup'
    )),
    tingkat TEXT NOT NULL CHECK (tingkat IN ('sedang', 'kritis_terkendali')),
    status TEXT NOT NULL DEFAULT 'terbuka' CHECK (status IN ('terbuka', 'selesai')),
    obat_id TEXT,
    batch_id TEXT,
    entitas_id TEXT,
    is_obat_terkendali INTEGER NOT NULL DEFAULT 0 CHECK (is_obat_terkendali IN (0, 1)),
    saldo_gabungan INTEGER,
    ringkasan TEXT NOT NULL,
    detail_json TEXT,
    kategori_temuan TEXT CHECK (kategori_temuan IS NULL OR kategori_temuan IN (
      'selisih_administratif_sync',
      'kehilangan_fisik_terkonfirmasi',
      'resolusi_atribut'
    )),
    qty_fisik_aktual INTEGER CHECK (qty_fisik_aktual IS NULL OR qty_fisik_aktual >= 0),
    alasan_rekonsiliasi TEXT,
    hasil_investigasi TEXT,
    nama_apoteker TEXT,
    nomor_sipa TEXT,
    mutasi_koreksi_id TEXT REFERENCES mutasi_stok(id),
    diselesaikan_oleh TEXT,
    diselesaikan_pada TEXT,
    source_device_id TEXT,
    created_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_sync_konflik_status_batch
  ON sync_konflik(status, batch_id)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_sync_konflik_status_tingkat
  ON sync_konflik(status, tingkat)
  ''',
  '''
  CREATE TABLE IF NOT EXISTS sync_audit_log (
    id TEXT PRIMARY KEY,
    waktu_log TEXT NOT NULL,
    device_id TEXT NOT NULL,
    aksi TEXT NOT NULL,
    petugas TEXT NOT NULL,
    nama_apoteker TEXT,
    nomor_sipa TEXT,
    catatan TEXT,
    detail_json TEXT
  )
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_sync_audit_log_no_update
  BEFORE UPDATE ON sync_audit_log
  BEGIN
    SELECT RAISE(ABORT, 'sync_audit_log bersifat append-only: UPDATE dilarang.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_sync_audit_log_no_delete
  BEFORE DELETE ON sync_audit_log
  BEGIN
    SELECT RAISE(ABORT, 'sync_audit_log bersifat append-only: DELETE dilarang.');
  END
  ''',
];

const List<String> kSchemaV6MutasiHlcIndexes = <String>[
  '''
  CREATE INDEX IF NOT EXISTS idx_mutasi_stok_batch_hlc
  ON mutasi_stok(batch_id, hlc_timestamp DESC, waktu_mutasi DESC, id DESC)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_mutasi_stok_obat_hlc
  ON mutasi_stok(obat_id, waktu_mutasi DESC, hlc_timestamp DESC, id DESC)
  ''',
];

const List<String> kSchemaV5MutableTriggersToDropDuringMigration = <String>[
  'trg_mutasi_stok_no_update',
  'trg_transaksi_immutable_fields',
  'trg_transaksi_item_no_update',
  'trg_transaksi_item_batch_no_update',
  'trg_retur_penjualan_no_update',
  'trg_retur_penjualan_item_no_update',
  'trg_pembelian_immutable_posted',
  'trg_pembelian_item_immutable_posted',
  'trg_stok_opname_immutable_non_draft',
  'trg_stok_opname_item_no_update_non_draft',
];

const List<String> kSchemaV6RecreateTriggersStatements = <String>[
  kTriggerMutasiStokNoUpdate,
  kTriggerTransaksiImmutableFieldsV5,
  kTriggerTransaksiItemNoUpdate,
  kTriggerTransaksiItemBatchNoUpdate,
  kTriggerReturPenjualanNoUpdate,
  kTriggerReturPenjualanItemNoUpdate,
  kTriggerPembelianImmutablePostedV5,
  kTriggerPembelianItemImmutablePostedV5,
  kTriggerStokOpnameImmutableNonDraft,
  kTriggerStokOpnameItemNoUpdateNonDraft,
];

const String kTriggerTransaksiImmutableFieldsV7 = '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_immutable_fields
  BEFORE UPDATE ON transaksi
  WHEN OLD.status_transaksi IN ('dibatalkan', 'retur_penuh')
    OR (
      OLD.status_transaksi = 'retur_sebagian'
      AND NEW.status_transaksi NOT IN ('retur_sebagian', 'retur_penuh')
    )
    OR (
      NEW.status_transaksi = 'dibatalkan'
      AND (
        OLD.status_transaksi != 'selesai'
        OR NEW.dibatalkan_pada IS NULL
        OR length(trim(COALESCE(NEW.alasan_batal, ''))) = 0
      )
    )
    OR (
      NEW.status_transaksi != 'dibatalkan'
      AND (
        OLD.dibatalkan_pada IS NOT NEW.dibatalkan_pada
        OR OLD.alasan_batal IS NOT NEW.alasan_batal
        OR OLD.dibatalkan_oleh IS NOT NEW.dibatalkan_oleh
      )
    )
    OR OLD.id IS NOT NEW.id
    OR OLD.nomor_nota IS NOT NEW.nomor_nota
    OR OLD.waktu_transaksi IS NOT NEW.waktu_transaksi
    OR OLD.subtotal IS NOT NEW.subtotal
    OR OLD.diskon_nota IS NOT NEW.diskon_nota
    OR OLD.pajak_nominal IS NOT NEW.pajak_nominal
    OR OLD.pembulatan_nominal IS NOT NEW.pembulatan_nominal
    OR OLD.tuslah_embalase IS NOT NEW.tuslah_embalase
    OR OLD.total_bayar IS NOT NEW.total_bayar
    OR OLD.total_tagihan IS NOT NEW.total_tagihan
    OR OLD.dibayar_dp IS NOT NEW.dibayar_dp
    OR OLD.metode_bayar IS NOT NEW.metode_bayar
    OR OLD.nominal_diterima IS NOT NEW.nominal_diterima
    OR OLD.kembalian IS NOT NEW.kembalian
    OR OLD.referensi_pembayaran IS NOT NEW.referensi_pembayaran
    OR OLD.nama_kasir IS NOT NEW.nama_kasir
    OR OLD.catatan IS NOT NEW.catatan
    OR OLD.shift_id IS NOT NEW.shift_id
    OR OLD.petugas_id IS NOT NEW.petugas_id
    OR OLD.resep_id IS NOT NEW.resep_id
    OR OLD.created_at IS NOT NEW.created_at
    OR OLD.source_device_id IS NOT NEW.source_device_id
    OR OLD.synced_at IS NOT NEW.synced_at
  BEGIN
    SELECT RAISE(ABORT, 'kolom finansial dan identitas transaksi tidak boleh diubah: hanya transisi status sah yang diizinkan.');
  END
''';

const List<String> kSchemaV7MutasiRebuildStatements = <String>[
  '''
  CREATE TABLE mutasi_stok_v7 (
    id TEXT PRIMARY KEY,
    waktu_mutasi TEXT NOT NULL,
    obat_id TEXT NOT NULL REFERENCES obat(id),
    batch_id TEXT NOT NULL REFERENCES batch_obat(id),
    nomor_batch_snapshot TEXT NOT NULL,
    tanggal_ed_snapshot TEXT NOT NULL,
    jenis_mutasi TEXT NOT NULL CHECK (jenis_mutasi IN (
      'saldo_awal',
      'pembelian_pbf',
      'penyesuaian_opname_masuk',
      'batal_transaksi_masuk',
      'penjualan_dispensing',
      'pemakaian_racikan',
      'pembatalan_racikan',
      'retur_pbf',
      'penyesuaian_opname_keluar',
      'penarikan_recall',
      'karantina_masuk',
      'pemakaian_internal',
      'retur_pelanggan_karantina',
      'pemusnahan'
    )),
    qty_masuk INTEGER NOT NULL DEFAULT 0 CHECK (qty_masuk >= 0),
    qty_keluar INTEGER NOT NULL DEFAULT 0 CHECK (qty_keluar >= 0),
    efek_stok_aktif INTEGER NOT NULL,
    efek_stok_karantina INTEGER NOT NULL,
    satuan_input TEXT NOT NULL,
    qty_input INTEGER NOT NULL CHECK (qty_input > 0),
    faktor_konversi_input INTEGER NOT NULL CHECK (faktor_konversi_input >= 1),
    harga_satuan_dasar INTEGER NOT NULL DEFAULT 0 CHECK (harga_satuan_dasar >= 0),
    saldo_akhir_batch INTEGER NOT NULL CHECK (saldo_akhir_batch >= 0),
    saldo_akhir_obat INTEGER NOT NULL CHECK (saldo_akhir_obat >= 0),
    jenis_ref TEXT,
    no_dokumen_ref TEXT,
    sumber_atau_tujuan TEXT,
    petugas TEXT NOT NULL DEFAULT 'Owner',
    catatan TEXT,
    source_device_id TEXT,
    hlc_timestamp TEXT,
    synced_at TEXT
  )
  ''',
  '''
  INSERT INTO mutasi_stok_v7 (
    id, waktu_mutasi, obat_id, batch_id, nomor_batch_snapshot, tanggal_ed_snapshot,
    jenis_mutasi, qty_masuk, qty_keluar, efek_stok_aktif, efek_stok_karantina,
    satuan_input, qty_input, faktor_konversi_input, harga_satuan_dasar,
    saldo_akhir_batch, saldo_akhir_obat, jenis_ref, no_dokumen_ref,
    sumber_atau_tujuan, petugas, catatan, source_device_id, hlc_timestamp, synced_at
  )
  SELECT
    id, waktu_mutasi, obat_id, batch_id, nomor_batch_snapshot, tanggal_ed_snapshot,
    jenis_mutasi, qty_masuk, qty_keluar, efek_stok_aktif, efek_stok_karantina,
    satuan_input, qty_input, faktor_konversi_input, harga_satuan_dasar,
    saldo_akhir_batch, saldo_akhir_obat, jenis_ref, no_dokumen_ref,
    sumber_atau_tujuan, petugas, catatan, source_device_id, hlc_timestamp, synced_at
  FROM mutasi_stok
  ''',
  'DROP TABLE mutasi_stok',
  'ALTER TABLE mutasi_stok_v7 RENAME TO mutasi_stok',
  '''
  CREATE INDEX IF NOT EXISTS idx_mutasi_stok_obat_waktu
  ON mutasi_stok(obat_id, waktu_mutasi DESC)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_mutasi_stok_batch
  ON mutasi_stok(batch_id, waktu_mutasi DESC)
  ''',
  ...kSchemaV6MutasiHlcIndexes,
  kTriggerMutasiStokNoUpdate,
  '''
  CREATE TRIGGER IF NOT EXISTS trg_mutasi_stok_no_delete
  BEFORE DELETE ON mutasi_stok
  BEGIN
    SELECT RAISE(ABORT, 'mutasi_stok bersifat append-only: DELETE dilarang.');
  END
  ''',
];

/// Kolom snapshot NPP (v8) untuk Register Obat Terkendali: nama/bentuk/kekuatan/
/// golongan master saat kejadian, plus nomor resep & identitas pasien.
/// Semua nullable agar rebuild tidak menolak baris lama.
const Map<String, String> kSchemaV8NppSnapshotColumns = <String, String>{
  'nama_obat_snapshot':
      'ALTER TABLE mutasi_stok ADD COLUMN nama_obat_snapshot TEXT',
  'bentuk_sediaan_snapshot':
      'ALTER TABLE mutasi_stok ADD COLUMN bentuk_sediaan_snapshot TEXT',
  'kekuatan_snapshot':
      'ALTER TABLE mutasi_stok ADD COLUMN kekuatan_snapshot TEXT',
  'golongan_obat_snapshot':
      'ALTER TABLE mutasi_stok ADD COLUMN golongan_obat_snapshot TEXT',
  'jenis_sp_snapshot':
      'ALTER TABLE mutasi_stok ADD COLUMN jenis_sp_snapshot TEXT',
  'nomor_resep_snapshot':
      'ALTER TABLE mutasi_stok ADD COLUMN nomor_resep_snapshot TEXT',
  'pasien_snapshot': 'ALTER TABLE mutasi_stok ADD COLUMN pasien_snapshot TEXT',
};

/// Backfill snapshot NPP untuk baris mutasi lama (v7): snapshot diambil dari
/// master obat pada saat migrasi, nomor resep/pasien dari dokumen terkait.
const List<String> kSchemaV8NppBackfillStatements = <String>[
  '''
  UPDATE mutasi_stok
  SET
    nama_obat_snapshot = (
      SELECT o.nama_obat FROM obat o WHERE o.id = mutasi_stok.obat_id
    ),
    bentuk_sediaan_snapshot = (
      SELECT o.bentuk_sediaan FROM obat o WHERE o.id = mutasi_stok.obat_id
    ),
    kekuatan_snapshot = (
      SELECT o.kekuatan FROM obat o WHERE o.id = mutasi_stok.obat_id
    ),
    golongan_obat_snapshot = (
      SELECT o.golongan_obat FROM obat o WHERE o.id = mutasi_stok.obat_id
    ),
    jenis_sp_snapshot = (
      SELECT o.jenis_sp FROM obat o WHERE o.id = mutasi_stok.obat_id
    ),
    nomor_resep_snapshot = CASE
      WHEN jenis_ref IN ('racikan', 'pembatalan_racikan') THEN no_dokumen_ref
      WHEN jenis_mutasi = 'retur_pelanggan_karantina' THEN (
        SELECT rs.nomor_resep
        FROM retur_penjualan rp
        JOIN transaksi t ON t.id = rp.transaksi_id
        JOIN resep rs ON rs.id = t.resep_id
        WHERE rp.nomor_retur = mutasi_stok.no_dokumen_ref
        LIMIT 1
      )
      ELSE (
        SELECT rs.nomor_resep
        FROM transaksi t
        JOIN resep rs ON rs.id = t.resep_id
        WHERE t.nomor_nota = mutasi_stok.no_dokumen_ref
        LIMIT 1
      )
    END,
    pasien_snapshot = CASE
      WHEN jenis_ref IN ('racikan', 'pembatalan_racikan') THEN (
        SELECT rs.nama_pasien FROM resep rs
        WHERE rs.nomor_resep = mutasi_stok.no_dokumen_ref
        LIMIT 1
      )
      WHEN jenis_mutasi IN (
        'penjualan_dispensing', 'retur_pelanggan_karantina'
      ) THEN sumber_atau_tujuan
      ELSE NULL
    END
  WHERE nama_obat_snapshot IS NULL
     OR golongan_obat_snapshot IS NULL
     OR nomor_resep_snapshot IS NULL
  ''',
];

const List<String> kSchemaV8NppIndexStatements = <String>[
  '''
  CREATE INDEX IF NOT EXISTS idx_mutasi_stok_npp_golongan
  ON mutasi_stok(golongan_obat_snapshot, jenis_sp_snapshot, waktu_mutasi)
  ''',
];

const List<String> kSchemaV7SyncKonflikRebuildStatements = <String>[
  '''
  CREATE TABLE sync_konflik_v7 (
    id TEXT PRIMARY KEY,
    nomor_rekonsiliasi TEXT UNIQUE,
    tipe_konflik TEXT NOT NULL CHECK (tipe_konflik IN (
      'stok_negatif_gabungan',
      'konflik_batch_identik',
      'duplikat_faktur_pbf',
      'konflik_atribut_obat',
      'konflik_barcode',
      'konflik_kode_unik',
      'konflik_status_batch',
      'konflik_shift_ganda',
      'konflik_pembelian_lunas_vs_batal',
      'konflik_over_retur',
      'periode_tertutup'
    )),
    tingkat TEXT NOT NULL CHECK (tingkat IN ('sedang', 'kritis_terkendali')),
    status TEXT NOT NULL DEFAULT 'terbuka' CHECK (status IN ('terbuka', 'selesai')),
    obat_id TEXT,
    batch_id TEXT,
    entitas_id TEXT,
    is_obat_terkendali INTEGER NOT NULL DEFAULT 0 CHECK (is_obat_terkendali IN (0, 1)),
    saldo_gabungan INTEGER,
    ringkasan TEXT NOT NULL,
    detail_json TEXT,
    kategori_temuan TEXT CHECK (kategori_temuan IS NULL OR kategori_temuan IN (
      'selisih_administratif_sync',
      'kehilangan_fisik_terkonfirmasi',
      'resolusi_atribut'
    )),
    qty_fisik_aktual INTEGER CHECK (qty_fisik_aktual IS NULL OR qty_fisik_aktual >= 0),
    alasan_rekonsiliasi TEXT,
    hasil_investigasi TEXT,
    nama_apoteker TEXT,
    nomor_sipa TEXT,
    mutasi_koreksi_id TEXT REFERENCES mutasi_stok(id),
    diselesaikan_oleh TEXT,
    diselesaikan_pada TEXT,
    source_device_id TEXT,
    created_at TEXT NOT NULL
  )
  ''',
  '''
  INSERT INTO sync_konflik_v7 (
    id, nomor_rekonsiliasi, tipe_konflik, tingkat, status, obat_id, batch_id,
    entitas_id, is_obat_terkendali, saldo_gabungan, ringkasan, detail_json,
    kategori_temuan, qty_fisik_aktual, alasan_rekonsiliasi, hasil_investigasi,
    nama_apoteker, nomor_sipa, mutasi_koreksi_id, diselesaikan_oleh,
    diselesaikan_pada, source_device_id, created_at
  )
  SELECT
    id, nomor_rekonsiliasi, tipe_konflik, tingkat, status, obat_id, batch_id,
    entitas_id, is_obat_terkendali, saldo_gabungan, ringkasan, detail_json,
    kategori_temuan, qty_fisik_aktual, alasan_rekonsiliasi, hasil_investigasi,
    nama_apoteker, nomor_sipa, mutasi_koreksi_id, diselesaikan_oleh,
    diselesaikan_pada, source_device_id, created_at
  FROM sync_konflik
  ''',
  'DROP TABLE sync_konflik',
  'ALTER TABLE sync_konflik_v7 RENAME TO sync_konflik',
  '''
  CREATE INDEX IF NOT EXISTS idx_sync_konflik_status_batch
  ON sync_konflik(status, batch_id)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_sync_konflik_status_tingkat
  ON sync_konflik(status, tingkat)
  ''',
];

/// Rebuild tabel jurnal saat CHECK tipe_sumber belum mendukung
/// 'pembalikan_bayar' (jurnal balik otomatis pembayaran ganda hasil
/// pemulihan cadangan penuh, v0.18). Semua nilai disalin apa adanya,
/// hanya definisi tabel yang diganti.
const List<String> kSchemaV30JurnalRebuildStatements = <String>[
  '''
  CREATE TABLE jurnal_v30 (
    id TEXT PRIMARY KEY,
    nomor_jurnal TEXT NOT NULL UNIQUE,
    tanggal TEXT NOT NULL CHECK (length(tanggal) = 10),
    tanggal_kas TEXT CHECK (tanggal_kas IS NULL OR length(tanggal_kas) = 10),
    waktu_posting TEXT NOT NULL,
    tipe_sumber TEXT NOT NULL CHECK (tipe_sumber IN ('penjualan', 'hpp_penjualan', 'pembelian', 'pembayaran_utang', 'potongan_retur_pbf', 'penyesuaian_batal', 'piutang', 'pelunasan_piutang', 'pembalikan_bayar', 'retur_penjualan', 'hpp_retur', 'void_penjualan', 'void_hpp', 'opname', 'pemusnahan', 'pemakaian_internal', 'penarikan_recall', 'batal_faktur_pbf', 'beban', 'modal', 'prive', 'aset_tetap', 'saldo_awal', 'koreksi')),
    sumber_id TEXT,
    kunci_idempoten TEXT NOT NULL UNIQUE,
    jurnal_asal_id TEXT REFERENCES jurnal(id),
    keterangan TEXT,
    no_bukti TEXT,
    jumlah_baris INTEGER NOT NULL CHECK (jumlah_baris >= 2),
    total_debit INTEGER NOT NULL CHECK (total_debit >= 0),
    total_kredit INTEGER NOT NULL CHECK (total_kredit >= 0),
    dibuat_oleh TEXT,
    source_device_id TEXT,
    synced_at TEXT,
    created_at TEXT NOT NULL,
    CHECK (total_debit = total_kredit)
  )
  ''',
  '''
  INSERT INTO jurnal_v30 (
    id, nomor_jurnal, tanggal, tanggal_kas, waktu_posting, tipe_sumber,
    sumber_id, kunci_idempoten, jurnal_asal_id, keterangan, no_bukti,
    jumlah_baris, total_debit, total_kredit, dibuat_oleh, source_device_id,
    synced_at, created_at
  )
  SELECT
    id, nomor_jurnal, tanggal, tanggal_kas, waktu_posting, tipe_sumber,
    sumber_id, kunci_idempoten, jurnal_asal_id, keterangan, no_bukti,
    jumlah_baris, total_debit, total_kredit, dibuat_oleh, source_device_id,
    synced_at, created_at
  FROM jurnal
  ''',
  'DROP TABLE jurnal',
  'ALTER TABLE jurnal_v30 RENAME TO jurnal',
];

/// Rebuild tabel transaksi saat CHECK status_bayar belum mendukung 'retur_sebagian'
/// (basis data v7 yang dibuat sebelum nilai ini ada). Semua nilai disalin apa adanya,
/// hanya definisi tabel yang diganti.
const List<String> kSchemaV7StatusBayarRebuildStatements = <String>[
  '''
  CREATE TABLE transaksi_v7b (
    id TEXT PRIMARY KEY,
    nomor_nota TEXT NOT NULL UNIQUE,
    waktu_transaksi TEXT NOT NULL,
    status_transaksi TEXT NOT NULL DEFAULT 'selesai' CHECK (status_transaksi IN (
      'selesai', 'dibatalkan', 'retur_sebagian', 'retur_penuh'
    )),
    subtotal INTEGER NOT NULL CHECK (subtotal >= 0),
    diskon_nota INTEGER NOT NULL DEFAULT 0 CHECK (diskon_nota >= 0 AND diskon_nota <= subtotal),
    pajak_nominal INTEGER NOT NULL DEFAULT 0 CHECK (pajak_nominal >= 0),
    pembulatan_nominal INTEGER NOT NULL DEFAULT 0,
    total_bayar INTEGER NOT NULL CHECK (total_bayar >= 0),
    metode_bayar TEXT NOT NULL CHECK (metode_bayar IN ('tunai', 'transfer', 'qris', 'tempo')),
    status_bayar TEXT NOT NULL DEFAULT 'lunas' CHECK (status_bayar IN ('belum_lunas', 'lunas', 'void', 'retur_sebagian')),
    total_tagihan INTEGER NOT NULL DEFAULT 0 CHECK (total_tagihan >= 0),
    dibayar_dp INTEGER NOT NULL DEFAULT 0 CHECK (dibayar_dp >= 0),
    sisa_piutang INTEGER NOT NULL DEFAULT 0 CHECK (sisa_piutang >= 0),
    nominal_diterima INTEGER NOT NULL CHECK (nominal_diterima >= 0),
    kembalian INTEGER NOT NULL CHECK (kembalian >= 0),
    referensi_pembayaran TEXT,
    nama_kasir TEXT NOT NULL DEFAULT 'Owner',
    catatan TEXT,
    dibatalkan_pada TEXT,
    alasan_batal TEXT,
    dibatalkan_oleh TEXT,
    created_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT,
    shift_id TEXT REFERENCES shift_kasir(id),
    petugas_id TEXT REFERENCES pengguna(id),
    resep_id TEXT REFERENCES resep(id),
    tuslah_embalase INTEGER NOT NULL DEFAULT 0 CHECK (tuslah_embalase >= 0)
  )
  ''',
  '''
  INSERT INTO transaksi_v7b (
    id, nomor_nota, waktu_transaksi, status_transaksi, subtotal, diskon_nota,
    pajak_nominal, pembulatan_nominal, total_bayar, metode_bayar,
    status_bayar, total_tagihan, dibayar_dp, sisa_piutang,
    nominal_diterima, kembalian, referensi_pembayaran, nama_kasir, catatan,
    dibatalkan_pada, alasan_batal, dibatalkan_oleh, created_at,
    source_device_id, synced_at, shift_id, petugas_id, resep_id, tuslah_embalase
  )
  SELECT
    id, nomor_nota, waktu_transaksi, status_transaksi, subtotal, diskon_nota,
    pajak_nominal, pembulatan_nominal, total_bayar, metode_bayar,
    status_bayar, total_tagihan, dibayar_dp, sisa_piutang,
    nominal_diterima, kembalian, referensi_pembayaran, nama_kasir, catatan,
    dibatalkan_pada, alasan_batal, dibatalkan_oleh, created_at,
    source_device_id, synced_at, shift_id, petugas_id, resep_id, tuslah_embalase
  FROM transaksi
  ''',
  'DROP TABLE transaksi',
  'ALTER TABLE transaksi_v7b RENAME TO transaksi',
  '''
  CREATE INDEX IF NOT EXISTS idx_transaksi_waktu
  ON transaksi(waktu_transaksi DESC)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_transaksi_status
  ON transaksi(status_transaksi, waktu_transaksi DESC)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_transaksi_shift ON transaksi(shift_id)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_transaksi_resep ON transaksi(resep_id)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_no_delete
  BEFORE DELETE ON transaksi
  BEGIN
    SELECT RAISE(ABORT, 'transaksi bersifat permanen demi jejak audit: DELETE dilarang.');
  END
  ''',
  kTriggerTransaksiImmutableFieldsV7,
];

/// Rebuild tabel transaksi agar CHECK metode_bayar mendukung 'tempo' (piutang pasien).
/// Aman untuk data lama: semua baris disalin utuh, hanya definisi tabel yang diganti.
const List<String> kSchemaV7TransaksiRebuildStatements = <String>[
  '''
  CREATE TABLE transaksi_v7 (
    id TEXT PRIMARY KEY,
    nomor_nota TEXT NOT NULL UNIQUE,
    waktu_transaksi TEXT NOT NULL,
    status_transaksi TEXT NOT NULL DEFAULT 'selesai' CHECK (status_transaksi IN (
      'selesai', 'dibatalkan', 'retur_sebagian', 'retur_penuh'
    )),
    subtotal INTEGER NOT NULL CHECK (subtotal >= 0),
    diskon_nota INTEGER NOT NULL DEFAULT 0 CHECK (diskon_nota >= 0 AND diskon_nota <= subtotal),
    pajak_nominal INTEGER NOT NULL DEFAULT 0 CHECK (pajak_nominal >= 0),
    pembulatan_nominal INTEGER NOT NULL DEFAULT 0,
    total_bayar INTEGER NOT NULL CHECK (total_bayar >= 0),
    metode_bayar TEXT NOT NULL CHECK (metode_bayar IN ('tunai', 'transfer', 'qris', 'tempo')),
    status_bayar TEXT NOT NULL DEFAULT 'lunas' CHECK (status_bayar IN ('belum_lunas', 'lunas', 'void', 'retur_sebagian')),
    total_tagihan INTEGER NOT NULL DEFAULT 0 CHECK (total_tagihan >= 0),
    dibayar_dp INTEGER NOT NULL DEFAULT 0 CHECK (dibayar_dp >= 0),
    sisa_piutang INTEGER NOT NULL DEFAULT 0 CHECK (sisa_piutang >= 0),
    nominal_diterima INTEGER NOT NULL CHECK (nominal_diterima >= 0),
    kembalian INTEGER NOT NULL CHECK (kembalian >= 0),
    referensi_pembayaran TEXT,
    nama_kasir TEXT NOT NULL DEFAULT 'Owner',
    catatan TEXT,
    dibatalkan_pada TEXT,
    alasan_batal TEXT,
    dibatalkan_oleh TEXT,
    created_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT,
    shift_id TEXT REFERENCES shift_kasir(id),
    petugas_id TEXT REFERENCES pengguna(id),
    resep_id TEXT REFERENCES resep(id),
    tuslah_embalase INTEGER NOT NULL DEFAULT 0 CHECK (tuslah_embalase >= 0)
  )
  ''',
  '''
  INSERT INTO transaksi_v7 (
    id, nomor_nota, waktu_transaksi, status_transaksi, subtotal, diskon_nota,
    pajak_nominal, pembulatan_nominal, total_bayar, metode_bayar,
    status_bayar, total_tagihan, dibayar_dp, sisa_piutang,
    nominal_diterima, kembalian, referensi_pembayaran, nama_kasir, catatan,
    dibatalkan_pada, alasan_batal, dibatalkan_oleh, created_at,
    source_device_id, synced_at, shift_id, petugas_id, resep_id, tuslah_embalase
  )
  SELECT
    id, nomor_nota, waktu_transaksi, status_transaksi, subtotal, diskon_nota,
    pajak_nominal, pembulatan_nominal, total_bayar, metode_bayar,
    CASE
      WHEN metode_bayar = 'tempo' THEN 'belum_lunas'
      WHEN status_transaksi = 'dibatalkan' THEN 'void'
      ELSE 'lunas'
    END,
    total_bayar,
    CASE WHEN metode_bayar = 'tempo' THEN 0 ELSE total_bayar END,
    CASE WHEN metode_bayar = 'tempo' THEN total_bayar ELSE 0 END,
    nominal_diterima, kembalian, referensi_pembayaran, nama_kasir, catatan,
    dibatalkan_pada, alasan_batal, dibatalkan_oleh, created_at,
    source_device_id, synced_at, shift_id, petugas_id, resep_id, tuslah_embalase
  FROM transaksi
  ''',
  'DROP TABLE transaksi',
  'ALTER TABLE transaksi_v7 RENAME TO transaksi',
  '''
  CREATE INDEX IF NOT EXISTS idx_transaksi_waktu
  ON transaksi(waktu_transaksi DESC)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_transaksi_status
  ON transaksi(status_transaksi, waktu_transaksi DESC)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_transaksi_shift ON transaksi(shift_id)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_transaksi_resep ON transaksi(resep_id)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_no_delete
  BEFORE DELETE ON transaksi
  BEGIN
    SELECT RAISE(ABORT, 'transaksi bersifat permanen demi jejak audit: DELETE dilarang.');
  END
  ''',
  kTriggerTransaksiImmutableFieldsV7,
];

const List<String> kSchemaV7TablesStatements = <String>[
  '''
  CREATE TABLE IF NOT EXISTS pengguna (
    id TEXT PRIMARY KEY,
    nama TEXT NOT NULL,
    peran TEXT NOT NULL CHECK (peran IN ('apj', 'apoteker_pendamping', 'ttk', 'kasir')),
    pin_hash TEXT NOT NULL,
    pin_salt TEXT NOT NULL,
    pin_iterations INTEGER NOT NULL DEFAULT 120000 CHECK (pin_iterations >= 120000),
    nomor_sipa TEXT,
    sipa_kadaluarsa TEXT,
    delegasi_terima_npp INTEGER NOT NULL DEFAULT 0 CHECK (delegasi_terima_npp IN (0, 1)),
    is_aktif INTEGER NOT NULL DEFAULT 1 CHECK (is_aktif IN (0, 1)),
    pin_failed_count INTEGER NOT NULL DEFAULT 0 CHECK (pin_failed_count >= 0),
    pin_locked_until TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT
  )
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_pengguna_no_delete
  BEFORE DELETE ON pengguna
  BEGIN
    SELECT RAISE(ABORT, 'pengguna tidak boleh di-hard-delete: nonaktifkan dengan is_aktif=0.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS shift_kasir (
    id TEXT PRIMARY KEY,
    nomor_shift TEXT NOT NULL UNIQUE,
    pengguna_id TEXT NOT NULL REFERENCES pengguna(id),
    apoteker_jaga_id TEXT REFERENCES pengguna(id),
    waktu_buka TEXT NOT NULL,
    modal_awal INTEGER NOT NULL DEFAULT 0 CHECK (modal_awal >= 0),
    waktu_tutup TEXT,
    status TEXT NOT NULL DEFAULT 'buka' CHECK (status IN ('buka', 'ditutup')),
    total_tunai INTEGER NOT NULL DEFAULT 0 CHECK (total_tunai >= 0),
    total_non_tunai INTEGER NOT NULL DEFAULT 0 CHECK (total_non_tunai >= 0),
    total_retur INTEGER NOT NULL DEFAULT 0 CHECK (total_retur >= 0),
    total_void INTEGER NOT NULL DEFAULT 0 CHECK (total_void >= 0),
    total_pelunasan_piutang INTEGER NOT NULL DEFAULT 0 CHECK (total_pelunasan_piutang >= 0),
    kas_fisik INTEGER CHECK (kas_fisik IS NULL OR kas_fisik >= 0),
    selisih_kas INTEGER,
    catatan TEXT,
    apj_penutup_id TEXT REFERENCES pengguna(id),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    source_device_id TEXT NOT NULL DEFAULT 'local',
    synced_at TEXT
  )
  ''',
  '''
  CREATE UNIQUE INDEX IF NOT EXISTS idx_shift_kasir_satu_buka_per_device
  ON shift_kasir(source_device_id)
  WHERE status = 'buka'
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_shift_kasir_status_waktu
  ON shift_kasir(status, waktu_buka DESC)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_shift_kasir_no_delete
  BEFORE DELETE ON shift_kasir
  BEGIN
    SELECT RAISE(ABORT, 'shift_kasir bersifat permanen demi jejak audit: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_shift_kasir_immutable_closed
  BEFORE UPDATE ON shift_kasir
  WHEN OLD.status = 'ditutup'
  BEGIN
    SELECT RAISE(ABORT, 'shift_kasir yang sudah ditutup bersifat permanen: tutup ulang atau edit dilarang.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS resep (
    id TEXT PRIMARY KEY,
    nomor_resep TEXT NOT NULL UNIQUE,
    nomor_urut_golongan INTEGER NOT NULL DEFAULT 1 CHECK (nomor_urut_golongan > 0),
    golongan_arsip TEXT NOT NULL DEFAULT 'reguler' CHECK (golongan_arsip IN (
      'reguler', 'prekursor', 'psikotropika', 'narkotika'
    )),
    tanggal_resep TEXT NOT NULL,
    waktu_terima TEXT NOT NULL,
    jenis_resep TEXT NOT NULL CHECK (jenis_resep IN ('biasa', 'racikan')),
    status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN (
      'draft', 'terskrin', 'ditangguhkan', 'diserahkan', 'dibatalkan'
    )),
    nama_pasien TEXT NOT NULL,
    usia_tahun INTEGER CHECK (usia_tahun IS NULL OR usia_tahun >= 0),
    jenis_kelamin TEXT CHECK (jenis_kelamin IS NULL OR jenis_kelamin IN ('L', 'P')),
    berat_badan_gram INTEGER CHECK (berat_badan_gram IS NULL OR berat_badan_gram > 0),
    alamat_pasien TEXT,
    no_hp_pasien TEXT,
    nama_dokter TEXT NOT NULL,
    sip_dokter TEXT,
    alamat_dokter TEXT,
    telp_dokter TEXT,
    paraf_dokter_ada INTEGER NOT NULL DEFAULT 0 CHECK (paraf_dokter_ada IN (0, 1)),
    jumlah_iter_dokter INTEGER NOT NULL DEFAULT 0 CHECK (jumlah_iter_dokter >= 0),
    resep_asli_tersimpan INTEGER NOT NULL DEFAULT 1 CHECK (resep_asli_tersimpan IN (0, 1)),
    skrining_administratif TEXT NOT NULL DEFAULT 'belum' CHECK (skrining_administratif IN (
      'belum', 'sesuai', 'tidak_sesuai', 'tidak_berlaku'
    )),
    skrining_farmasetik TEXT NOT NULL DEFAULT 'belum' CHECK (skrining_farmasetik IN (
      'belum', 'sesuai', 'tidak_sesuai', 'tidak_berlaku'
    )),
    skrining_klinis TEXT NOT NULL DEFAULT 'belum' CHECK (skrining_klinis IN (
      'belum', 'sesuai', 'tidak_sesuai', 'tidak_berlaku'
    )),
    catatan_administratif TEXT,
    catatan_farmasetik TEXT,
    catatan_klinis TEXT,
    apoteker_skrining_id TEXT REFERENCES pengguna(id),
    waktu_skrining TEXT,
    tuslah_embalase INTEGER NOT NULL DEFAULT 0 CHECK (tuslah_embalase >= 0),
    catatan TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_resep_status_waktu
  ON resep(status, waktu_terima DESC)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_resep_golongan_arsip
  ON resep(golongan_arsip, nomor_urut_golongan DESC)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_resep_no_delete_non_draft
  BEFORE DELETE ON resep
  WHEN OLD.status != 'draft'
  BEGIN
    SELECT RAISE(ABORT, 'resep non-draft wajib diarsipkan minimal 5 tahun: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS resep_item (
    id TEXT PRIMARY KEY,
    resep_id TEXT NOT NULL REFERENCES resep(id),
    obat_id TEXT NOT NULL REFERENCES obat(id),
    satuan_id TEXT NOT NULL REFERENCES satuan_obat(id),
    qty_input INTEGER NOT NULL CHECK (qty_input > 0),
    qty_dasar INTEGER NOT NULL CHECK (qty_dasar > 0),
    aturan_pakai TEXT,
    signa TEXT,
    is_racikan INTEGER NOT NULL DEFAULT 0 CHECK (is_racikan IN (0, 1)),
    qty_disiapkan_dasar INTEGER NOT NULL DEFAULT 0 CHECK (qty_disiapkan_dasar >= 0),
    qty_diserahkan_dasar INTEGER NOT NULL DEFAULT 0 CHECK (qty_diserahkan_dasar >= 0),
    urutan_baris INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    source_device_id TEXT
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_resep_item_resep
  ON resep_item(resep_id, urutan_baris ASC)
  ''',
  '''
  CREATE TABLE IF NOT EXISTS racikan (
    id TEXT PRIMARY KEY,
    resep_item_id TEXT NOT NULL UNIQUE REFERENCES resep_item(id),
    bentuk TEXT NOT NULL CHECK (bentuk IN (
      'puyer', 'kapsul', 'salep', 'krim', 'sirup', 'tetes', 'lain'
    )),
    subtipe_cairan TEXT CHECK (subtipe_cairan IS NULL OR subtipe_cairan IN (
      'air_tanpa_pengawet', 'air_berpengawet', 'non_air', 'suspensi', 'emulsi'
    )),
    is_topikal INTEGER NOT NULL DEFAULT 0 CHECK (is_topikal IN (0, 1)),
    is_obat_luar_atau_suntik INTEGER NOT NULL DEFAULT 0 CHECK (is_obat_luar_atau_suntik IN (0, 1)),
    jumlah_sediaan INTEGER NOT NULL CHECK (jumlah_sediaan > 0),
    satuan_sediaan TEXT NOT NULL,
    bobot_per_sediaan_mg INTEGER CHECK (bobot_per_sediaan_mg IS NULL OR bobot_per_sediaan_mg > 0),
    aturan_pakai TEXT NOT NULL,
    bud_hari INTEGER NOT NULL CHECK (bud_hari > 0),
    bud_tanggal TEXT NOT NULL,
    dasar_bud TEXT NOT NULL,
    cara_simpan TEXT NOT NULL,
    warna_etiket TEXT NOT NULL CHECK (warna_etiket IN ('putih', 'biru')),
    kocok_dahulu INTEGER NOT NULL DEFAULT 0 CHECK (kocok_dahulu IN (0, 1)),
    edukasi_habiskan INTEGER NOT NULL DEFAULT 0 CHECK (edukasi_habiskan IN (0, 1)),
    status_racikan TEXT NOT NULL DEFAULT 'selesai' CHECK (status_racikan IN ('selesai', 'dibatalkan')),
    apoteker_peracik_id TEXT NOT NULL REFERENCES pengguna(id),
    waktu_peracik TEXT NOT NULL,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT
  )
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_racikan_no_delete
  BEFORE DELETE ON racikan
  BEGIN
    SELECT RAISE(ABORT, 'racikan tidak boleh dihapus: gunakan pembatalan_racikan append-only.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS racikan_bahan (
    id TEXT PRIMARY KEY,
    racikan_id TEXT NOT NULL REFERENCES racikan(id),
    obat_id TEXT NOT NULL REFERENCES obat(id),
    batch_id TEXT NOT NULL REFERENCES batch_obat(id),
    qty_dasar INTEGER NOT NULL CHECK (qty_dasar > 0),
    mutasi_id TEXT NOT NULL REFERENCES mutasi_stok(id),
    urutan_baris INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL,
    source_device_id TEXT
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_racikan_bahan_racikan
  ON racikan_bahan(racikan_id, urutan_baris ASC)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_racikan_bahan_no_update
  BEFORE UPDATE ON racikan_bahan
  BEGIN
    SELECT RAISE(ABORT, 'racikan_bahan bersifat append-only: UPDATE dilarang.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_racikan_bahan_no_delete
  BEFORE DELETE ON racikan_bahan
  BEGIN
    SELECT RAISE(ABORT, 'racikan_bahan bersifat append-only: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS resep_komunikasi (
    id TEXT PRIMARY KEY,
    resep_id TEXT NOT NULL REFERENCES resep(id),
    waktu TEXT NOT NULL,
    kanal TEXT NOT NULL CHECK (kanal IN ('telepon', 'wa', 'langsung', 'lain')),
    lawan_bicara TEXT NOT NULL,
    hasil TEXT NOT NULL,
    apoteker_id TEXT NOT NULL REFERENCES pengguna(id),
    created_at TEXT NOT NULL,
    source_device_id TEXT
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_resep_komunikasi_resep
  ON resep_komunikasi(resep_id, waktu DESC)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_resep_komunikasi_no_update
  BEFORE UPDATE ON resep_komunikasi
  BEGIN
    SELECT RAISE(ABORT, 'resep_komunikasi bersifat append-only: UPDATE dilarang.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_resep_komunikasi_no_delete
  BEFORE DELETE ON resep_komunikasi
  BEGIN
    SELECT RAISE(ABORT, 'resep_komunikasi bersifat append-only: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS salinan_resep (
    id TEXT PRIMARY KEY,
    nomor_salinan TEXT NOT NULL UNIQUE,
    resep_id TEXT NOT NULL REFERENCES resep(id),
    jenis TEXT NOT NULL CHECK (jenis IN ('salinan', 'iter')),
    iter_ke INTEGER NOT NULL DEFAULT 0 CHECK (iter_ke >= 0),
    status_penyerahan TEXT NOT NULL CHECK (status_penyerahan IN ('det', 'detur', 'nedet', 'nedetur')),
    apoteker_id TEXT NOT NULL REFERENCES pengguna(id),
    waktu_dibuat TEXT NOT NULL,
    catatan TEXT,
    created_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_salinan_resep_resep
  ON salinan_resep(resep_id, waktu_dibuat DESC)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_salinan_resep_no_update
  BEFORE UPDATE ON salinan_resep
  BEGIN
    SELECT RAISE(ABORT, 'salinan_resep bersifat append-only: UPDATE dilarang.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_salinan_resep_no_delete
  BEFORE DELETE ON salinan_resep
  BEGIN
    SELECT RAISE(ABORT, 'salinan_resep bersifat append-only: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS pembelian_pembayaran (
    id TEXT PRIMARY KEY,
    pembelian_id TEXT NOT NULL REFERENCES pembelian(id),
    jenis_entri TEXT NOT NULL DEFAULT 'pembayaran' CHECK (jenis_entri IN (
      'pembayaran', 'potongan_retur', 'penyesuaian_batal'
    )),
    tanggal TEXT NOT NULL,
    nominal INTEGER NOT NULL CHECK (nominal > 0),
    metode TEXT NOT NULL CHECK (metode IN ('tunai', 'transfer', 'qris')),
    nomor_referensi TEXT,
    nomor_faktur_snapshot TEXT,
    nomor_sp_snapshot TEXT,
    nomor_ba_retur TEXT,
    nama_apj_snapshot TEXT,
    catatan TEXT,
    apoteker_id TEXT REFERENCES pengguna(id),
    created_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_pembelian_pembayaran_pembelian
  ON pembelian_pembayaran(pembelian_id, tanggal ASC, created_at ASC)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_pembelian_pembayaran_no_update
  BEFORE UPDATE ON pembelian_pembayaran
  BEGIN
    SELECT RAISE(ABORT, 'pembelian_pembayaran bersifat append-only: UPDATE dilarang.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_pembelian_pembayaran_no_delete
  BEFORE DELETE ON pembelian_pembayaran
  BEGIN
    SELECT RAISE(ABORT, 'pembelian_pembayaran bersifat append-only: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS piutang (
    id TEXT PRIMARY KEY,
    nomor_piutang TEXT NOT NULL UNIQUE,
    transaksi_id TEXT NOT NULL UNIQUE REFERENCES transaksi(id),
    nama_debitur TEXT NOT NULL,
    no_hp_debitur TEXT NOT NULL,
    alamat_debitur TEXT NOT NULL,
    total_piutang INTEGER NOT NULL CHECK (total_piutang > 0),
    sisa_piutang INTEGER NOT NULL CHECK (sisa_piutang >= 0),
    retur_offset_awal INTEGER NOT NULL DEFAULT 0 CHECK (retur_offset_awal >= 0),
    tanggal_piutang TEXT NOT NULL,
    jatuh_tempo TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'aktif' CHECK (status IN ('aktif', 'lunas', 'dibatalkan')),
    apoteker_id TEXT REFERENCES pengguna(id),
    dibuat_oleh TEXT CHECK (dibuat_oleh IS NULL OR dibuat_oleh IN ('apj', 'apoteker_pendamping', 'ttk', 'kasir')),
    voided_at TEXT,
    catatan TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_piutang_status_jt
  ON piutang(status, jatuh_tempo ASC)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_piutang_no_delete
  BEFORE DELETE ON piutang
  BEGIN
    SELECT RAISE(ABORT, 'piutang bersifat permanen demi jejak audit: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS piutang_pembayaran (
    id TEXT PRIMARY KEY,
    piutang_id TEXT NOT NULL REFERENCES piutang(id),
    tanggal TEXT NOT NULL,
    nominal INTEGER NOT NULL CHECK (nominal > 0),
    metode TEXT NOT NULL CHECK (metode IN ('tunai', 'transfer', 'qris')),
    nomor_referensi TEXT,
    catatan TEXT,
    kasir_id TEXT REFERENCES pengguna(id),
    diterima_oleh TEXT CHECK (diterima_oleh IS NULL OR diterima_oleh IN ('apj', 'apoteker_pendamping', 'ttk', 'kasir')),
    shift_id TEXT REFERENCES shift_kasir(id),
    created_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_piutang_pembayaran_piutang
  ON piutang_pembayaran(piutang_id, tanggal ASC, created_at ASC)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_piutang_pembayaran_no_update
  BEFORE UPDATE ON piutang_pembayaran
  BEGIN
    SELECT RAISE(ABORT, 'piutang_pembayaran bersifat append-only: UPDATE dilarang.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_piutang_pembayaran_no_delete
  BEFORE DELETE ON piutang_pembayaran
  BEGIN
    SELECT RAISE(ABORT, 'piutang_pembayaran bersifat append-only: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TABLE IF NOT EXISTS audit_apotek (
    id TEXT PRIMARY KEY,
    waktu TEXT NOT NULL,
    aktor_id TEXT REFERENCES pengguna(id),
    aktor_nama TEXT,
    aktor_peran TEXT NOT NULL CHECK (aktor_peran IN (
      'apj', 'apoteker_pendamping', 'ttk', 'kasir', 'sistem'
    )),
    aksi TEXT NOT NULL,
    entitas TEXT NOT NULL,
    entitas_id TEXT,
    detail_json TEXT,
    created_at TEXT NOT NULL,
    source_device_id TEXT
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_audit_apotek_waktu
  ON audit_apotek(waktu DESC, created_at DESC)
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_audit_apotek_no_update
  BEFORE UPDATE ON audit_apotek
  BEGIN
    SELECT RAISE(ABORT, 'audit_apotek bersifat append-only: UPDATE dilarang.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_audit_apotek_no_delete
  BEFORE DELETE ON audit_apotek
  BEGIN
    SELECT RAISE(ABORT, 'audit_apotek bersifat append-only: DELETE dilarang.');
  END
  ''',
];

const List<String> kSchemaStatements = <String>[
  ...kSchemaV1Statements,
  ...kSchemaV2Statements,
  ...kSchemaV3Statements,
  kSchemaV4AlterReturMetodeRefund,
  ...kSchemaV4Statements,
  ...kSchemaV5TriggerStatements,
  ...kSchemaV6TablesStatements,
  ...kSchemaV6RecreateTriggersStatements,
  ...kSchemaV7TablesStatements,
  kTriggerTransaksiImmutableFieldsV7,
];

/// v9: dasar akuntansi (Fase 5). Tujuh tabel baru, kolom PPN per satuan,
/// ambang materialitas, trigger append-only jurnal, dan trigger atomisitas
/// `jumlah_baris`. Tidak mengubah `mutasi_stok`, `transaksi`, atau `piutang`.
const List<String> kSchemaV9TablesStatements = <String>[
  '''
  CREATE TABLE IF NOT EXISTS akun (
    id TEXT PRIMARY KEY,
    kode TEXT NOT NULL UNIQUE,
    nama TEXT NOT NULL,
    tipe TEXT NOT NULL CHECK (tipe IN ('aset', 'kewajiban', 'ekuitas', 'pendapatan', 'hpp', 'beban', 'pendapatan_lain', 'beban_lain')),
    saldo_normal TEXT NOT NULL CHECK (saldo_normal IN ('debit', 'kredit')),
    is_sistem INTEGER NOT NULL DEFAULT 0 CHECK (is_sistem IN (0, 1)),
    is_aktif INTEGER NOT NULL DEFAULT 1 CHECK (is_aktif IN (0, 1)),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE TABLE IF NOT EXISTS jurnal (
    id TEXT PRIMARY KEY,
    nomor_jurnal TEXT NOT NULL UNIQUE,
    tanggal TEXT NOT NULL CHECK (length(tanggal) = 10),
    tanggal_kas TEXT CHECK (tanggal_kas IS NULL OR length(tanggal_kas) = 10),
    waktu_posting TEXT NOT NULL,
    tipe_sumber TEXT NOT NULL CHECK (tipe_sumber IN ('penjualan', 'hpp_penjualan', 'pembelian', 'pembayaran_utang', 'potongan_retur_pbf', 'penyesuaian_batal', 'piutang', 'pelunasan_piutang', 'pembalikan_bayar', 'retur_penjualan', 'hpp_retur', 'void_penjualan', 'void_hpp', 'opname', 'pemusnahan', 'pemakaian_internal', 'penarikan_recall', 'batal_faktur_pbf', 'beban', 'modal', 'prive', 'aset_tetap', 'saldo_awal', 'koreksi')),
    sumber_id TEXT,
    kunci_idempoten TEXT NOT NULL UNIQUE,
    jurnal_asal_id TEXT REFERENCES jurnal(id),
    keterangan TEXT,
    no_bukti TEXT,
    jumlah_baris INTEGER NOT NULL CHECK (jumlah_baris >= 2),
    total_debit INTEGER NOT NULL CHECK (total_debit >= 0),
    total_kredit INTEGER NOT NULL CHECK (total_kredit >= 0),
    dibuat_oleh TEXT,
    source_device_id TEXT,
    synced_at TEXT,
    created_at TEXT NOT NULL,
    CHECK (total_debit = total_kredit)
  )
  ''',
  '''
  CREATE TABLE IF NOT EXISTS jurnal_baris (
    id TEXT PRIMARY KEY,
    jurnal_id TEXT NOT NULL REFERENCES jurnal(id),
    akun_id TEXT NOT NULL REFERENCES akun(id),
    debit INTEGER NOT NULL CHECK (debit >= 0),
    kredit INTEGER NOT NULL CHECK (kredit >= 0),
    memo TEXT,
    urutan INTEGER NOT NULL DEFAULT 0,
    CHECK ((debit > 0 AND kredit = 0) OR (kredit > 0 AND debit = 0))
  )
  ''',
  '''
  CREATE TABLE IF NOT EXISTS periode_akuntansi (
    id TEXT PRIMARY KEY,
    kode TEXT NOT NULL UNIQUE,
    tanggal_awal TEXT NOT NULL CHECK (length(tanggal_awal) = 10),
    tanggal_akhir TEXT NOT NULL CHECK (length(tanggal_akhir) = 10),
    status TEXT NOT NULL DEFAULT 'terbuka' CHECK (status IN ('terbuka', 'menunggu_konfirmasi', 'ditutup')),
    diminta_tutup_pada TEXT,
    ditutup_pada TEXT,
    ditutup_oleh TEXT,
    created_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE TABLE IF NOT EXISTS periode_tutup_konfirmasi (
    periode_id TEXT NOT NULL REFERENCES periode_akuntansi(id),
    device_id TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'menunggu' CHECK (status IN ('menunggu', 'setuju', 'tolak')),
    outbox_kosong INTEGER NOT NULL DEFAULT 0 CHECK (outbox_kosong IN (0, 1)),
    konfirmasi_pada TEXT,
    created_at TEXT NOT NULL,
    PRIMARY KEY (periode_id, device_id)
  )
  ''',
  '''
  CREATE TABLE IF NOT EXISTS saldo_awal_akun (
    id TEXT PRIMARY KEY,
    akun_id TEXT NOT NULL REFERENCES akun(id),
    tanggal_bukti TEXT NOT NULL CHECK (length(tanggal_bukti) = 10),
    nominal INTEGER NOT NULL CHECK (nominal >= 0),
    no_bukti TEXT NOT NULL CHECK (length(trim(no_bukti)) > 0),
    keterangan TEXT,
    status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'final')),
    dibekukan_pada TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE TABLE IF NOT EXISTS jurnal_manual_draf (
    id TEXT PRIMARY KEY,
    template TEXT NOT NULL CHECK (template IN ('beban', 'modal', 'prive', 'aset_tetap', 'koreksi')),
    akun_debit_id TEXT NOT NULL REFERENCES akun(id),
    akun_kredit_id TEXT NOT NULL REFERENCES akun(id),
    nominal INTEGER NOT NULL CHECK (nominal > 0),
    tanggal TEXT NOT NULL CHECK (length(tanggal) = 10),
    no_bukti TEXT,
    keterangan TEXT,
    jurnal_asal_id TEXT REFERENCES jurnal(id),
    status TEXT NOT NULL DEFAULT 'menunggu_otorisasi' CHECK (status IN ('menunggu_otorisasi', 'disetujui', 'ditolak')),
    dibuat_oleh TEXT,
    disetujui_oleh TEXT,
    disetujui_pada TEXT,
    jurnal_id TEXT REFERENCES jurnal(id),
    source_device_id TEXT,
    created_at TEXT NOT NULL,
    CHECK (akun_debit_id != akun_kredit_id)
  )
  ''',
];

const List<String> kSchemaV9IndexStatements = <String>[
  '''
  CREATE INDEX IF NOT EXISTS idx_jurnal_tanggal_tipe
  ON jurnal(tanggal, tipe_sumber)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_jurnal_sumber
  ON jurnal(tipe_sumber, sumber_id)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_jurnal_baris_jurnal
  ON jurnal_baris(jurnal_id, urutan)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_jurnal_baris_akun
  ON jurnal_baris(akun_id)
  ''',
  '''
  CREATE UNIQUE INDEX IF NOT EXISTS idx_saldo_awal_final_per_akun
  ON saldo_awal_akun(akun_id) WHERE status = 'final'
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_periode_konfirmasi_status
  ON periode_tutup_konfirmasi(periode_id, status)
  ''',
];

/// Trigger append-only dan atomisitas jurnal. `jumlah_baris` dijaga oleh
/// trigger BEFORE INSERT: baris ke-N+1 ditolak bila kepala hanya menyatakan N.
/// Kepala tanpa baris penuh tidak mungkin tersimpan karena aplikasi menghitung
/// ulang jumlah baris sebelum commit dan rollback bila tidak sama.
const List<String> kSchemaV9TriggerStatements = <String>[
  '''
  CREATE TRIGGER IF NOT EXISTS trg_jurnal_no_update
  BEFORE UPDATE ON jurnal
  BEGIN
    SELECT RAISE(ABORT, 'jurnal append-only: UPDATE dilarang, pakai jurnal koreksi.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_jurnal_no_delete
  BEFORE DELETE ON jurnal
  BEGIN
    SELECT RAISE(ABORT, 'jurnal append-only: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_jurnal_baris_no_update
  BEFORE UPDATE ON jurnal_baris
  BEGIN
    SELECT RAISE(ABORT, 'jurnal_baris append-only: UPDATE dilarang.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_jurnal_baris_no_delete
  BEFORE DELETE ON jurnal_baris
  BEGIN
    SELECT RAISE(ABORT, 'jurnal_baris append-only: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_jurnal_baris_max_rows
  BEFORE INSERT ON jurnal_baris
  WHEN (
    SELECT COUNT(*) FROM jurnal_baris WHERE jurnal_id = NEW.jurnal_id
  ) >= (
    SELECT jumlah_baris FROM jurnal WHERE id = NEW.jurnal_id
  )
  BEGIN
    SELECT RAISE(ABORT, 'jumlah_baris kepala jurnal lebih kecil dari baris nyata.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_saldo_awal_final_no_update
  BEFORE UPDATE ON saldo_awal_akun
  WHEN OLD.status = 'final'
  BEGIN
    SELECT RAISE(ABORT, 'saldo_awal_akun final immutable: koreksi lewat jurnal koreksi.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_saldo_awal_final_no_delete
  BEFORE DELETE ON saldo_awal_akun
  WHEN OLD.status = 'final'
  BEGIN
    SELECT RAISE(ABORT, 'saldo_awal_akun final immutable: DELETE dilarang.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_jurnal_manual_draf_immutable
  BEFORE UPDATE ON jurnal_manual_draf
  WHEN OLD.status != 'menunggu_otorisasi'
  BEGIN
    SELECT RAISE(ABORT, 'jurnal_manual_draf sudah diputus: immutable.');
  END
  ''',
  '''
  CREATE TRIGGER IF NOT EXISTS trg_jurnal_manual_draf_no_delete
  BEFORE DELETE ON jurnal_manual_draf
  WHEN OLD.status != 'menunggu_otorisasi'
  BEGIN
    SELECT RAISE(ABORT, 'jurnal_manual_draf sudah diputus: DELETE dilarang.');
  END
  ''',
  /// Retur baru wajib membagi nilai retur ke dpp/ppn/tuslah/pembulatan.
  /// Pola lama (keempat kolom nol, sebelum pemisahan PPN) tetap diterima
  /// supaya data lama dan penyimpanan lama tidak putus; pemisahan yang
  /// tidak balance ditolak.
  '''
  CREATE TRIGGER IF NOT EXISTS trg_retur_nilai_retur_seimbang
  AFTER INSERT ON retur_penjualan
  WHEN NEW.dpp_retur + NEW.ppn_retur + NEW.tuslah_retur + NEW.pembulatan_retur
       != NEW.total_nilai_retur
   AND NOT (
         NEW.dpp_retur = 0 AND NEW.ppn_retur = 0
         AND NEW.tuslah_retur = 0 AND NEW.pembulatan_retur = 0
       )
  BEGIN
    SELECT RAISE(ABORT, 'dpp_retur + ppn_retur + tuslah_retur + pembulatan_retur harus sama dengan total_nilai_retur.');
  END
  ''',
];

/// Kolom tambahan v9 pada tabel lama, ditambah via ALTER TABLE bila belum ada.
const Map<String, Map<String, String>> kSchemaV9AlterColumns =
    <String, Map<String, String>>{
  'pengaturan_apotek': <String, String>{
    'ambang_materialitas_persen':
        'ALTER TABLE pengaturan_apotek ADD COLUMN ambang_materialitas_persen INTEGER NOT NULL DEFAULT 2 CHECK (ambang_materialitas_persen BETWEEN 1 AND 100)',
  },
  'retur_penjualan': <String, String>{
    'dpp_retur':
        'ALTER TABLE retur_penjualan ADD COLUMN dpp_retur INTEGER NOT NULL DEFAULT 0 CHECK (dpp_retur >= 0)',
    'ppn_retur':
        'ALTER TABLE retur_penjualan ADD COLUMN ppn_retur INTEGER NOT NULL DEFAULT 0 CHECK (ppn_retur >= 0)',
    'tuslah_retur':
        'ALTER TABLE retur_penjualan ADD COLUMN tuslah_retur INTEGER NOT NULL DEFAULT 0 CHECK (tuslah_retur >= 0)',
    'pembulatan_retur':
        'ALTER TABLE retur_penjualan ADD COLUMN pembulatan_retur INTEGER NOT NULL DEFAULT 0',
  },
  'pembelian_item': <String, String>{
    'ppn_satuan_dasar':
        'ALTER TABLE pembelian_item ADD COLUMN ppn_satuan_dasar INTEGER NOT NULL DEFAULT 0 CHECK (ppn_satuan_dasar >= 0)',
  },
  'batch_obat': <String, String>{
    'ppn_satuan_dasar':
        'ALTER TABLE batch_obat ADD COLUMN ppn_satuan_dasar INTEGER NOT NULL DEFAULT 0 CHECK (ppn_satuan_dasar >= 0)',
    'hpp_tanpa_ppn':
        'ALTER TABLE batch_obat ADD COLUMN hpp_tanpa_ppn INTEGER NOT NULL DEFAULT 0 CHECK (hpp_tanpa_ppn >= 0)',
  },
};

/// Backfill idempoten: retur lama memindahkan seluruh nilai ke `dpp_retur`
/// (label "valuasi lama tanpa pemisahan PPN" tampil di diagnostik), batch lama
/// memakai biaya termasuk PPN (`ppn_satuan_dasar = 0`).
const List<String> kSchemaV9BackfillStatements = <String>[
  '''
  UPDATE retur_penjualan
  SET dpp_retur = total_nilai_retur,
      ppn_retur = 0,
      tuslah_retur = 0,
      pembulatan_retur = 0
  WHERE dpp_retur = 0 AND ppn_retur = 0 AND tuslah_retur = 0 AND pembulatan_retur = 0
  ''',
  '''
  UPDATE batch_obat
  SET ppn_satuan_dasar = 0,
      hpp_tanpa_ppn = harga_beli_satuan_dasar
  WHERE ppn_satuan_dasar = 0 AND hpp_tanpa_ppn = 0
  ''',
];

/// Backfill idempoten v10: batch lama (pra-alur-pembelian-menulis-HPP) yang
/// masih memakai biaya termasuk PPN dihitung ulang dari detail pembelian
/// (ppn_masukan_item / qty_total_dasar). Batch tanpa jejak pembelian
/// dibiarkan memakai fallback `harga_beli_satuan_dasar` (termasuk PPN).
const List<String> kSchemaV10BackfillStatements = <String>[
  '''
  UPDATE batch_obat
  SET ppn_satuan_dasar = (
    SELECT pi.ppn_masukan_item / pi.qty_total_dasar
    FROM pembelian_item pi
    JOIN pembelian p ON p.id = pi.pembelian_id
    WHERE pi.obat_id = batch_obat.obat_id
      AND pi.nomor_batch = batch_obat.nomor_batch
      AND pi.tanggal_ed = batch_obat.tanggal_ed
      AND pi.ppn_masukan_item > 0
      AND pi.qty_total_dasar > 0
    ORDER BY p.created_at ASC, pi.urutan_baris ASC
    LIMIT 1
  )
  WHERE ppn_satuan_dasar = 0
    AND EXISTS (
      SELECT 1
      FROM pembelian_item pi2
      WHERE pi2.obat_id = batch_obat.obat_id
        AND pi2.nomor_batch = batch_obat.nomor_batch
        AND pi2.tanggal_ed = batch_obat.tanggal_ed
        AND pi2.ppn_masukan_item > 0
    )
  ''',
  '''
  UPDATE batch_obat
  SET hpp_tanpa_ppn = harga_beli_satuan_dasar - ppn_satuan_dasar
  WHERE ppn_satuan_dasar > 0
    AND hpp_tanpa_ppn IN (0, harga_beli_satuan_dasar)
    AND harga_beli_satuan_dasar >= ppn_satuan_dasar
  ''',
];

/// Bagan akun awal (seed, `is_sistem = 1`). Id diturunkan deterministik dari
/// urutan baris supaya sama di semua perangkat tanpa generator acak.
const List<List<String>> kSchemaV9CoaSeedRows = <List<String>>[
  <String>['1-1000', 'Kas', 'aset', 'debit'],
  <String>['1-1100', 'Bank dan QRIS', 'aset', 'debit'],
  <String>['1-1200', 'Piutang Usaha', 'aset', 'debit'],
  <String>['1-1300', 'Persediaan Obat', 'aset', 'debit'],
  <String>['1-1400', 'PPN Masukan', 'aset', 'debit'],
  <String>['1-1500', 'Aset Tetap', 'aset', 'debit'],
  <String>['2-1000', 'Utang PBF', 'kewajiban', 'kredit'],
  <String>['2-1100', 'PPN Keluaran', 'kewajiban', 'kredit'],
  <String>['2-1200', 'Utang Lain', 'kewajiban', 'kredit'],
  <String>['2-1300', 'Saldo Pelanggan / Credit Note', 'kewajiban', 'kredit'],
  <String>['3-1000', 'Modal Pemilik', 'ekuitas', 'kredit'],
  <String>['3-1100', 'Prive', 'ekuitas', 'debit'],
  <String>['3-2000', 'Saldo Awal / Laba Ditahan', 'ekuitas', 'kredit'],
  <String>['4-1000', 'Penjualan Obat', 'pendapatan', 'kredit'],
  <String>['4-1100', 'Tuslah dan Embalase', 'pendapatan', 'kredit'],
  <String>['4-1200', 'Retur Penjualan', 'pendapatan', 'debit'],
  <String>['4-1300', 'Diskon Penjualan', 'pendapatan', 'debit'],
  <String>['4-1400', 'Pembulatan Penjualan', 'pendapatan', 'kredit'],
  <String>['5-1000', 'HPP Penjualan', 'hpp', 'debit'],
  <String>['6-1000', 'Beban Gaji', 'beban', 'debit'],
  <String>['6-1100', 'Beban Sewa', 'beban', 'debit'],
  <String>['6-1200', 'Beban Listrik dan Air', 'beban', 'debit'],
  <String>['6-1300', 'Beban Operasional Lain', 'beban', 'debit'],
  <String>['6-1400', 'Beban Pemakaian Internal', 'beban', 'debit'],
  <String>['7-1000', 'Pendapatan Lain', 'pendapatan_lain', 'kredit'],
  <String>['7-1100', 'Selisih Lebih Stok Opname', 'pendapatan_lain', 'kredit'],
  <String>['8-1000', 'Beban Lain', 'beban_lain', 'debit'],
  <String>['8-1100', 'Selisih Kurang Stok Opname', 'beban_lain', 'debit'],
  <String>['8-1200', 'Beban Susut dan Pemusnahan', 'beban_lain', 'debit'],
  <String>['8-1300', 'Beban Pajak dan Administrasi', 'beban_lain', 'debit'],
];

/// Id akun seed deterministik: urutan baris di `kSchemaV9CoaSeedRows`.
String kSchemaV9CoaId(int index) =>
    'c0a00000-0000-0000-0000-${(index + 1).toString().padLeft(12, '0')}';

// ---------------------------------------------------------------------------
// v11 (v0.7.0): akun kas, master rak, kunci idempoten SP, tipe konflik baru
// ---------------------------------------------------------------------------

/// Tabel master v11.
const List<String> kSchemaV11TablesStatements = <String>[
  '''
  CREATE TABLE IF NOT EXISTS akun_kas (
    id TEXT PRIMARY KEY,
    akun_id TEXT NOT NULL REFERENCES akun(id),
    kode TEXT NOT NULL UNIQUE,
    nama TEXT NOT NULL CHECK (length(trim(nama)) > 0),
    jenis TEXT NOT NULL CHECK (jenis IN (
      'kas_kecil', 'kas_tokoh', 'qris', 'rekening_bank'
    )),
    is_default INTEGER NOT NULL DEFAULT 0 CHECK (is_default IN (0, 1)),
    is_aktif INTEGER NOT NULL DEFAULT 1 CHECK (is_aktif IN (0, 1)),
    source_device_id TEXT,
    synced_at TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',
  '''
  CREATE TABLE IF NOT EXISTS rak (
    id TEXT PRIMARY KEY,
    kode TEXT NOT NULL UNIQUE,
    nama TEXT NOT NULL CHECK (length(trim(nama)) > 0),
    zona_suhu TEXT CHECK (zona_suhu IS NULL OR zona_suhu IN (
      'suhu_ruang', 'sejuk', 'dingin', 'beku'
    )),
    is_aktif INTEGER NOT NULL DEFAULT 1 CHECK (is_aktif IN (0, 1)),
    source_device_id TEXT,
    synced_at TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )
  ''',
];

const List<String> kSchemaV11IndexStatements = <String>[
  '''
  CREATE INDEX IF NOT EXISTS idx_akun_kas_aktif_nama
  ON akun_kas(is_aktif, nama)
  ''',
  '''
  CREATE UNIQUE INDEX IF NOT EXISTS idx_akun_kas_default
  ON akun_kas(is_default) WHERE is_default = 1
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_rak_aktif_nama
  ON rak(is_aktif, nama)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_obat_rak
  ON obat(rak_id)
  ''',
  '''
  CREATE UNIQUE INDEX IF NOT EXISTS idx_surat_pesanan_kunci_idempoten
  ON surat_pesanan(kunci_idempoten) WHERE kunci_idempoten IS NOT NULL
  ''',
];

/// Rebuild sync_konflik saat CHECK tipe_konflik belum mendukung tipe baru
/// v11 (konflik_saldo_awal_nominal, jurnal_beracun). Semua baris disalin
/// apa adanya; hanya definisi CHECK yang diganti.
const List<String> kSchemaV11SyncKonflikRebuildStatements = <String>[
  '''
  CREATE TABLE sync_konflik_v11 (
    id TEXT PRIMARY KEY,
    nomor_rekonsiliasi TEXT UNIQUE,
    tipe_konflik TEXT NOT NULL CHECK (tipe_konflik IN (
      'stok_negatif_gabungan',
      'konflik_batch_identik',
      'duplikat_faktur_pbf',
      'konflik_atribut_obat',
      'konflik_barcode',
      'konflik_kode_unik',
      'konflik_status_batch',
      'konflik_shift_ganda',
      'konflik_pembelian_lunas_vs_batal',
      'konflik_over_retur',
      'periode_tertutup',
      'konflik_saldo_awal_nominal',
      'jurnal_beracun'
    )),
    tingkat TEXT NOT NULL CHECK (tingkat IN ('sedang', 'kritis_terkendali')),
    status TEXT NOT NULL DEFAULT 'terbuka' CHECK (status IN ('terbuka', 'selesai')),
    obat_id TEXT,
    batch_id TEXT,
    entitas_id TEXT,
    is_obat_terkendali INTEGER NOT NULL DEFAULT 0 CHECK (is_obat_terkendali IN (0, 1)),
    saldo_gabungan INTEGER,
    ringkasan TEXT NOT NULL,
    detail_json TEXT,
    kategori_temuan TEXT CHECK (kategori_temuan IS NULL OR kategori_temuan IN (
      'selisih_administratif_sync',
      'kehilangan_fisik_terkonfirmasi',
      'resolusi_atribut'
    )),
    qty_fisik_aktual INTEGER CHECK (qty_fisik_aktual IS NULL OR qty_fisik_aktual >= 0),
    alasan_rekonsiliasi TEXT,
    hasil_investigasi TEXT,
    nama_apoteker TEXT,
    nomor_sipa TEXT,
    mutasi_koreksi_id TEXT REFERENCES mutasi_stok(id),
    diselesaikan_oleh TEXT,
    diselesaikan_pada TEXT,
    source_device_id TEXT,
    created_at TEXT NOT NULL
  )
  ''',
  '''
  INSERT INTO sync_konflik_v11 (
    id, nomor_rekonsiliasi, tipe_konflik, tingkat, status, obat_id, batch_id,
    entitas_id, is_obat_terkendali, saldo_gabungan, ringkasan, detail_json,
    kategori_temuan, qty_fisik_aktual, alasan_rekonsiliasi, hasil_investigasi,
    nama_apoteker, nomor_sipa, mutasi_koreksi_id, diselesaikan_oleh,
    diselesaikan_pada, source_device_id, created_at
  )
  SELECT
    id, nomor_rekonsiliasi, tipe_konflik, tingkat, status, obat_id, batch_id,
    entitas_id, is_obat_terkendali, saldo_gabungan, ringkasan, detail_json,
    kategori_temuan, qty_fisik_aktual, alasan_rekonsiliasi, hasil_investigasi,
    nama_apoteker, nomor_sipa, mutasi_koreksi_id, diselesaikan_oleh,
    diselesaikan_pada, source_device_id, created_at
  FROM sync_konflik
  ''',
  'DROP TABLE sync_konflik',
  'ALTER TABLE sync_konflik_v11 RENAME TO sync_konflik',
  '''
  CREATE INDEX IF NOT EXISTS idx_sync_konflik_status_batch
  ON sync_konflik(status, batch_id)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_sync_konflik_status_tingkat
  ON sync_konflik(status, tingkat)
  ''',
];

/// Rebuild v11 tabel `sync_applied_events` agar status `gagal` (event
/// beracun yang dicatat lalu dilewati) diterima CHECK. Tanpa ini, pencatatan
/// kegagalan event akan gagal sendiri dan menghentikan siklus sync.
const List<String> kSchemaV11SyncAppliedEventsRebuildStatements = <String>[
  '''
  CREATE TABLE sync_applied_events_v11 (
    event_id TEXT PRIMARY KEY,
    server_seq INTEGER,
    source_device_id TEXT NOT NULL,
    event_type TEXT NOT NULL,
    applied_at TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('applied', 'skipped_self', 'skipped_duplicate', 'gagal'))
  )
  ''',
  '''
  INSERT INTO sync_applied_events_v11 (
    event_id, server_seq, source_device_id, event_type, applied_at, status
  )
  SELECT
    event_id, server_seq, source_device_id, event_type, applied_at, status
  FROM sync_applied_events
  ''',
  'DROP TABLE sync_applied_events',
  'ALTER TABLE sync_applied_events_v11 RENAME TO sync_applied_events',
];

/// Backfill idempoten v11: tiap nilai `lokasi_rak` unik pada obat menjadi
/// satu baris rak (1:1). Id dan kode rak diturunkan deterministik dari
/// nilai teks sehingga sama di semua perangkat tanpa generator acak.
const List<String> kSchemaV11RakBackfillStatements = <String>[
  '''
  INSERT OR IGNORE INTO rak (
    id, kode, nama, zona_suhu, is_aktif, created_at, updated_at
  )
  SELECT
    'rak-' || lower(hex(trim(o.lokasi_rak))),
    'RAK-' || printf('%03d', (
      SELECT COUNT(DISTINCT trim(o2.lokasi_rak))
      FROM obat o2
      WHERE o2.lokasi_rak IS NOT NULL
        AND length(trim(o2.lokasi_rak)) > 0
        AND trim(o2.lokasi_rak) <= trim(o.lokasi_rak)
    )),
    trim(o.lokasi_rak),
    NULL,
    1,
    o.created_at,
    o.updated_at
  FROM obat o
  WHERE o.lokasi_rak IS NOT NULL
    AND length(trim(o.lokasi_rak)) > 0
  ''',
  '''
  UPDATE obat
  SET rak_id = (
    SELECT r.id FROM rak r WHERE r.nama = trim(obat.lokasi_rak) LIMIT 1
  )
  WHERE rak_id IS NULL
    AND lokasi_rak IS NOT NULL
    AND length(trim(lokasi_rak)) > 0
  ''',
];

/// Seed akun kas bawaan: `Kas Kecil` memetakan akun `1-1000` (Kas) sebagai
/// default penerimaan tunai, `Bank dan QRIS` memetakan akun `1-1100`.
/// INSERT OR IGNORE sehingga aman dijalankan berulang.
const List<List<String>> kSchemaV11AkunKasSeedRows = <List<String>>[
  <String>['akunkas-kas-kecil', 'KAS-01', 'Kas Kecil', 'kas_kecil', '1', '1-1000'],
  <String>['akunkas-bank', 'BNK-01', 'Bank dan QRIS', 'rekening_bank', '0', '1-1100'],
];

/// Kolom analitik v0.9.0 (tanpa menaikkan user_version): lead time dan
/// safety stock per obat untuk usul belanja. NULL berarti pakai default
/// apotek (lead time 7 hari, safety stock 0). Ditambahkan lewat ALTER
/// yang dijaga PRAGMA table_info sehingga aman untuk DB lama.
const String kSchemaV13AlterObatLeadTime =
    'ALTER TABLE obat ADD COLUMN lead_time_hari INTEGER '
    'CHECK (lead_time_hari IS NULL OR lead_time_hari > 0)';

const String kSchemaV13AlterObatSafetyStock =
    'ALTER TABLE obat ADD COLUMN safety_stock INTEGER '
    'CHECK (safety_stock IS NULL OR safety_stock >= 0)';

/// Index bantu v12 untuk laporan kas berbasis `tanggal_kas`.
const List<String> kSchemaV12IndexStatements = <String>[
  '''
  CREATE INDEX IF NOT EXISTS idx_jurnal_tanggal_kas
  ON jurnal(tanggal_kas)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_jurnal_tipe_sumber_id
  ON jurnal(tipe_sumber, sumber_id)
  ''',
];

// ---------------------------------------------------------------------------
// v13 (v0.8.0): absensi, jadwal kerja, target penjualan, member poin
// ---------------------------------------------------------------------------

const String kSchemaTempoVoidRefundSnapshot = '''
  CREATE TABLE IF NOT EXISTS piutang_void_refund_snapshot (
    transaksi_id TEXT PRIMARY KEY REFERENCES transaksi(id),
    dibatalkan_pada TEXT NOT NULL,
    jurnal_id TEXT NOT NULL,
    nominal INTEGER NOT NULL CHECK (typeof(nominal) = 'integer' AND nominal >= 0)
  )
''';

const List<String> kSchemaV13TablesStatements = <String>[
  '''
  CREATE TABLE IF NOT EXISTS absensi (
    id TEXT PRIMARY KEY,
    petugas_id TEXT NOT NULL,
    tanggal TEXT NOT NULL CHECK (length(tanggal) = 10),
    shift_id TEXT NOT NULL,
    jam_masuk TEXT,
    jam_pulang TEXT,
    catatan TEXT,
    koreksi_oleh TEXT,
    alasan_koreksi TEXT,
    device_id TEXT NOT NULL,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT
  )
  ''',
  '''
  CREATE UNIQUE INDEX IF NOT EXISTS idx_absensi_petugas_tanggal_shift
  ON absensi(petugas_id, tanggal, shift_id)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_absensi_tanggal
  ON absensi(tanggal, shift_id)
  ''',
  '''
  CREATE TABLE IF NOT EXISTS jadwal_shift (
    id TEXT PRIMARY KEY,
    tanggal TEXT NOT NULL CHECK (length(tanggal) = 10),
    shift_id TEXT NOT NULL,
    petugas_id TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'draf' CHECK (status IN ('draf', 'final')),
    dibuat_oleh TEXT,
    disetujui_oleh TEXT,
    catatan TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT
  )
  ''',
  '''
  CREATE UNIQUE INDEX IF NOT EXISTS idx_jadwal_shift_tanggal_petugas
  ON jadwal_shift(tanggal, petugas_id)
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_jadwal_shift_tanggal_shift
  ON jadwal_shift(tanggal, shift_id)
  ''',
  '''
  CREATE TABLE IF NOT EXISTS jadwal_shift_revisi (
    id TEXT PRIMARY KEY,
    jadwal_id TEXT NOT NULL,
    tanggal TEXT NOT NULL,
    shift_id TEXT,
    petugas_id TEXT,
    status_sebelum TEXT NOT NULL,
    status_sesudah TEXT NOT NULL,
    catatan TEXT,
    diubah_oleh TEXT,
    waktu TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_jadwal_shift_revisi_jadwal
  ON jadwal_shift_revisi(jadwal_id, waktu)
  ''',
  '''
  CREATE TABLE IF NOT EXISTS target_penjualan (
    id TEXT PRIMARY KEY,
    periode TEXT NOT NULL CHECK (
      length(periode) = 7 AND substr(periode, 5, 1) = '-'
    ),
    sasaran TEXT NOT NULL CHECK (sasaran IN ('toko', 'petugas')),
    petugas_id TEXT,
    nominal INTEGER NOT NULL CHECK (nominal >= 0),
    dibuat_oleh TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT,
    CHECK (
      (sasaran = 'toko' AND petugas_id IS NULL) OR
      (sasaran = 'petugas' AND petugas_id IS NOT NULL)
    )
  )
  ''',
  '''
  CREATE UNIQUE INDEX IF NOT EXISTS idx_target_penjualan_unik
  ON target_penjualan(periode, sasaran, COALESCE(petugas_id, ''))
  ''',
  '''
  CREATE TABLE IF NOT EXISTS member (
    id TEXT PRIMARY KEY,
    nama TEXT NOT NULL CHECK (length(trim(nama)) > 0),
    telepon TEXT,
    tanggal_daftar TEXT NOT NULL CHECK (length(tanggal_daftar) = 10),
    aktif INTEGER NOT NULL DEFAULT 1 CHECK (aktif IN (0, 1)),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT
  )
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_member_nama
  ON member(aktif, nama COLLATE NOCASE)
  ''',
  '''
  CREATE TABLE IF NOT EXISTS member_poin_mutasi (
    id TEXT PRIMARY KEY,
    member_id TEXT NOT NULL REFERENCES member(id),
    tipe TEXT NOT NULL CHECK (tipe IN ('earn', 'redeem', 'koreksi')),
    poin INTEGER NOT NULL CHECK (poin > 0),
    rujukan_transaksi_id TEXT,
    alasan TEXT,
    dibuat_oleh TEXT,
    waktu TEXT NOT NULL,
    created_at TEXT NOT NULL,
    source_device_id TEXT,
    synced_at TEXT
  )
  ''',
  '''
  CREATE UNIQUE INDEX IF NOT EXISTS idx_member_poin_earn_unik
  ON member_poin_mutasi(rujukan_transaksi_id)
  WHERE tipe = 'earn' AND rujukan_transaksi_id IS NOT NULL
  ''',
  '''
  CREATE INDEX IF NOT EXISTS idx_member_poin_member
  ON member_poin_mutasi(member_id, waktu)
  ''',
];

const indeksFakturAktif = '''
  CREATE UNIQUE INDEX idx_pembelian_supplier_faktur_aktif
  ON pembelian(supplier_id, nomor_faktur, tanggal_faktur)
  WHERE status_faktur != 'dibatalkan'
''';
