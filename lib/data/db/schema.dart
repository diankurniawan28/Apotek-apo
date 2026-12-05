const List<String> kSchemaStatements = <String>[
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
  ON mutasi_stok(obat_id, waktu_mutasi DESC, rowid DESC)
  ''',
  '''
  CREATE INDEX idx_mutasi_stok_batch
  ON mutasi_stok(batch_id, waktu_mutasi DESC, rowid DESC)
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
