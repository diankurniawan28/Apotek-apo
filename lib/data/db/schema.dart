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
  '''
  CREATE TRIGGER trg_mutasi_stok_no_update
  BEFORE UPDATE ON mutasi_stok
  BEGIN
    SELECT RAISE(ABORT, 'mutasi_stok bersifat append-only: UPDATE dilarang.');
  END
  ''',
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
    metode_bayar TEXT NOT NULL CHECK (metode_bayar IN ('tunai', 'transfer', 'qris')),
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
  '''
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
  ''',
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
  '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_item_no_update
  BEFORE UPDATE ON transaksi_item
  BEGIN
    SELECT RAISE(ABORT, 'transaksi_item bersifat append-only: UPDATE dilarang.');
  END
  ''',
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
  '''
  CREATE TRIGGER IF NOT EXISTS trg_transaksi_item_batch_no_update
  BEFORE UPDATE ON transaksi_item_batch
  BEGIN
    SELECT RAISE(ABORT, 'transaksi_item_batch bersifat append-only: UPDATE dilarang.');
  END
  ''',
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
  '''
  CREATE TRIGGER IF NOT EXISTS trg_retur_penjualan_no_update
  BEFORE UPDATE ON retur_penjualan
  BEGIN
    SELECT RAISE(ABORT, 'retur_penjualan bersifat append-only: UPDATE dilarang.');
  END
  ''',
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
  '''
  CREATE TRIGGER IF NOT EXISTS trg_retur_penjualan_item_no_update
  BEFORE UPDATE ON retur_penjualan_item
  BEGIN
    SELECT RAISE(ABORT, 'retur_penjualan_item bersifat append-only: UPDATE dilarang.');
  END
  ''',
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

const List<String> kSchemaStatements = <String>[
  ...kSchemaV1Statements,
  ...kSchemaV2Statements,
  ...kSchemaV3Statements,
];
