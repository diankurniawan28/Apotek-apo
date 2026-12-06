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
    status TEXT NOT NULL CHECK (status IN ('applied', 'skipped_self', 'skipped_duplicate'))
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
      'konflik_status_batch'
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

const List<String> kSchemaStatements = <String>[
  ...kSchemaV1Statements,
  ...kSchemaV2Statements,
  ...kSchemaV3Statements,
  kSchemaV4AlterReturMetodeRefund,
  ...kSchemaV4Statements,
  ...kSchemaV5TriggerStatements,
  ...kSchemaV6TablesStatements,
  ...kSchemaV6RecreateTriggersStatements,
];
