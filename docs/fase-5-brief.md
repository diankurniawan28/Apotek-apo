# Brief Fase 5: Laporan Laba Rugi, Arus Kas, dan Neraca

Status: **revisi putaran 2 untuk ditinjau Lead dan QA**. Belum ada implementasi luas.
Basis kode: `main` commit `2b54e4f` (`v0.5.1+9`, skema SQLite v8).
Ruang lingkup dokumen: struktur teknis, definisi rumus, kriteria terima, dan migrasi.

## 1. Tujuan dan batas

Tujuan: tiga laporan keuangan yang bisa ditelusuri sampai dokumen sumber, dihitung dari satu buku jurnal internal, bukan dari gabungan tabel yang berbeda tanpa aturan posting.

- **Laba Rugi**: akrual, per periode.
- **Arus Kas**: basis kas, per periode, dipisah tunai dan non-tunai.
- **Neraca**: posisi per tanggal, dengan saldo pembuka per akun.
- **Sumber angka**: hanya jurnal. Tabel transaksi, pembelian, mutasi stok, piutang, dan utang dipakai untuk membentuk jurnal dan untuk pemeriksaan silang, bukan untuk menghitung laporan langsung.
- **Uang**: integer Rupiah (`int`/`BigInt`), tanpa `double`/`float`.
- **Stok**: tetap dari `mutasi_stok` per batch dan ED (FEFO). Jurnal hanya menyimpan nilai Rupiah, tidak pernah menimpa qty atau saldo stok.
- **Data**: fixture sintetis. Tidak ada data pasien atau transaksi asli.

Batas yang disengaja: laporan ini **bukan** laporan akuntansi formal yang lengkap. Tanpa bagan akun lengkap, saldo pembuka, dan pencatatan seluruh beban non-kasir, laporan diberi label **Parsial** dan tanggal mulai pembukuan. Tidak ada klaim "neraca lengkap" atau "audited".

## 2. Keputusan final owner dan pilihan yang masih terbuka

### 2.1 Keputusan final owner (terkunci)

| No | Keputusan | Isi |
| :-- | :--- | :--- |
| K1 | HPP FIFO per batch | HPP memakai biaya perolehan batch yang keluar sesuai FEFO. Rata-rata tertimbang tidak dipakai. |
| K2 | Tanggal mulai pembukuan | Hari owner menyelesaikan saldo pembuka. Transaksi sebelum tanggal itu ditandai "pra-pembukuan" dan tidak masuk laporan. |
| K3 | Periode tutup buku | Bulanan. Boleh dikosongkan selama owner belum butuh. |
| K4 | Aset tetap | Hanya pencatatan perolehan aset tetap, tanpa penyusutan otomatis. |
| K5 | Ambang materialitas | Pengaturan owner di aplikasi: pilihan 1%, 2%, 5%, atau isian angka sendiri. **Default 2% dari laba bersih periode sebelum beban pajak penghasilan.** Disimpan di pengaturan, bukan hardcode. Owner bisa mengubahnya kapan saja. |

### 2.2 Pilihan yang masih terbuka (tidak menghalangi revisi)

| No | Pertanyaan | Default aman di brief | Alasan |
| :-- | :--- | :--- | :--- |
| O1 | Retur campuran: refund kas atau credit note? | Kas/Bank. Credit note hanya bila owner memilih di layar retur. | Kas lebih sederhana dan cocok alur refund yang sudah ada. |
| O2 | Void setelah pembayaran piutang: refund atau saldo pelanggan? | Kas/Bank. Saldo pelanggan (credit note) hanya bila owner memilih. | Refund langsung lebih mudah direkonsiliasi. |
| O3 | Penyusutan aset tetap | Tidak ada di MVP. | Butuh kebijakan umur ekonomis dan metode; ditunda agar tidak mengarang angka. |

Bila owner tidak menjawab O1-O3, brief ini dipakai dengan default di atas.

## 3. Peta data yang diverifikasi

| Kebutuhan | Sumber yang ada | Catatan |
| :--- | :--- | :--- |
| Penjualan | `transaksi`, `transaksi_item`, `transaksi_item_batch` | `subtotal`, `diskon_nota`, `pajak_nominal`, `tuslah_embalase`, `pembulatan_nominal`, `total_bayar`, `metode_bayar`, `status_transaksi`, `status_bayar`, `dibatalkan_pada`. |
| HPP penjualan | `transaksi_item_batch.qty_dasar` + biaya batch | Biaya batch ada di `batch_obat.harga_beli_satuan_dasar` dan `pembelian_item.hpp_satuan_dasar`. Batch tanpa biaya (0) ditandai, bukan dianggap gratis. |
| Pembelian | `pembelian`, `pembelian_item`, `pembelian_pembayaran` | `total_faktur`, `total_ppn_masukan`, `metode_pembayaran`, `status_pembayaran`, `status_faktur` (`draft`, `diposting`, `dibatalkan`), `jenis_entri` (`pembayaran`, `potongan_retur`, `penyesuaian_batal`). |
| Utang PBF | `pembelian` + `pembelian_pembayaran` | Sisa = `total_faktur` - pembayaran - potongan retur (pola `KeuanganRepository`). |
| Piutang | `piutang`, `piutang_pembayaran` | Sisa tersimpan di `piutang.sisa_piutang`; pembayaran append-only. |
| Retur pelanggan | `retur_penjualan`, `retur_penjualan_item` | `total_nilai_retur`, `metode_refund`, `nilai_potong_piutang`; barang masuk karantina lewat `mutasi_stok`. |
| Void | `transaksi.status_transaksi = 'dibatalkan'`, `dibatalkan_pada` | Tidak ada hapus. |
| Stok opname | `stok_opname`, `stok_opname_item` | `nilai_selisih`, `hpp_satuan_dasar`, mutasi masuk/keluar. |
| Pemakaian internal dan recall | `mutasi_stok` jenis `pemakaian_internal`, `penarikan_recall` | Tidak ada dokumen keuangan khusus; nilai mengikuti biaya batch. |
| Kas shift | `shift_kasir` | `modal_awal`, `total_tunai`, `total_non_tunai`, `total_retur`, `total_void`, `total_pelunasan_piutang`, `kas_fisik`, `selisih_kas`. Modal shift adalah kas laci, bukan modal pemilik. |
| Beban non-kasir | **tidak ada** | Belum ada tabel beban, gaji, sewa, listrik, prive, atau setoran modal. Perlu input manual. |
| Bagan akun / jurnal | **tidak ada** | Perlu tabel baru skema v9. |

Kesimpulan peta data: penjualan, pembelian, piutang, utang, retur, void, stok, pemakaian internal, dan recall sudah cukup untuk membentuk jurnal. Beban di luar transaksi apotek belum punya sumber, jadi harus ada input manual kecil.

## 4. Model akuntansi

### 4.1 Prinsip

1. **Double-entry**: setiap jurnal punya minimal dua baris, total debit = total kredit, nominal integer Rupiah.
2. **Append-only**: jurnal dan baris tidak boleh diubah atau dihapus. Koreksi dibuat sebagai jurnal pembalik yang merujuk jurnal asal.
3. **Idempoten**: setiap jurnal punya kunci sumber unik, misalnya `penjualan:<id>:pendapatan` dan `penjualan:<id>:hpp`. Sync ulang tidak menggandakan jurnal.
4. **Satu arah posting**: dokumen final langsung menulis jurnal di transaksi database yang sama. Tidak ada laporan yang membaca tabel dokumen secara langsung.
5. **Periode tertutup tidak ditulis ulang**: jurnal dengan tanggal di periode tertutup ditolak. Koreksi masuk ke periode terbuka pertama dengan `jurnal_asal_id` dan alasan.
6. **Atomisitas**: kepala jurnal dan seluruh baris ditulis dalam satu transaksi database. Jumlah baris nyata harus sama dengan `jumlah_baris` di kepala; bila tidak, seluruh transaksi dibatalkan.
7. **Otorisasi kedua**: jurnal manual hanya diposting setelah disetujui pengguna kedua berperan APJ. Pembuat tidak bisa menyetujui jurnalnya sendiri.

### 4.2 Pengaturan dan kolom tambahan

**Pengaturan (tabel `pengaturan_apotek`)**

- `ambang_materialitas_persen INTEGER NOT NULL DEFAULT 2 CHECK (ambang_materialitas_persen BETWEEN 1 AND 100)`.
- Layar pengaturan menampilkan pilihan 1%, 2%, 5%, dan isian angka sendiri (integer 1-100).
- Nilai nominal ambang = `laba_bersih_periode * ambang_materialitas_persen ~/ 100` (integer, dibulatkan ke bawah).
- Default 2% dipakai sejak jurnal pertama, tanpa perlu migrasi nilai.

**Kolom tambahan pada tabel lama**

| Tabel | Kolom baru | Aturan |
| :--- | :--- | :--- |
| `retur_penjualan` | `dpp_retur INTEGER NOT NULL DEFAULT 0` | DPP bersih yang diretur, tanpa PPN. |
| `retur_penjualan` | `ppn_retur INTEGER NOT NULL DEFAULT 0` | PPN yang diretur, bila PKP. |
| `retur_penjualan` | `tuslah_retur INTEGER NOT NULL DEFAULT 0` | Tuslah yang diretur. |
| `retur_penjualan` | `pembulatan_retur INTEGER NOT NULL DEFAULT 0` | Pembulatan yang diretur, bisa negatif. |
| `retur_penjualan` | CHECK `dpp_retur + ppn_retur + tuslah_retur + pembulatan_retur = total_nilai_retur` | Menjaga satu sumber nilai retur. |
| `pembelian_item` | `ppn_satuan_dasar INTEGER NOT NULL DEFAULT 0` | PPN per satuan dasar item. |
| `batch_obat` | `ppn_satuan_dasar INTEGER NOT NULL DEFAULT 0` | PPN per satuan dasar batch. |
| `batch_obat` | `hpp_tanpa_ppn INTEGER NOT NULL DEFAULT 0` | `hpp_satuan_dasar - ppn_satuan_dasar`; untuk PKP. |

Backfill: baris retur lama diisi `dpp_retur = total_nilai_retur`, `ppn_retur = 0`, `tuslah_retur = 0`, `pembulatan_retur = 0`, karena laporan belum berjalan dan tidak ada jurnal yang perlu disesuaikan. Batch lama diisi `ppn_satuan_dasar = 0` dan `hpp_tanpa_ppn = hpp_satuan_dasar`; label "valuasi lama tanpa pemisahan PPN" tetap tampil di diagnostik.

### 4.3 Skema v9 (6 tabel baru)

**`akun`** (bagan akun)

| Kolom | Tipe | Aturan |
| :--- | :--- | :--- |
| `id` | TEXT | PK, UUID |
| `kode` | TEXT | UNIQUE, mis. `1-1000` |
| `nama` | TEXT | mis. "Kas" |
| `tipe` | TEXT | CHECK: `aset`, `kewajiban`, `ekuitas`, `pendapatan`, `hpp`, `beban`, `pendapatan_lain`, `beban_lain` |
| `saldo_normal` | TEXT | CHECK: `debit`, `kredit` |
| `is_sistem` | INTEGER | 1 untuk akun bawaan, tidak bisa dihapus |
| `is_aktif` | INTEGER | soft-archive |
| `created_at`, `updated_at` | TEXT | |

**`jurnal`** (kepala jurnal)

| Kolom | Tipe | Aturan |
| :--- | :--- | :--- |
| `id` | TEXT | PK, UUID (identitas stabil antar perangkat) |
| `nomor_jurnal` | TEXT | UNIQUE, nomor tampil dengan sufiks perangkat |
| `tanggal` | TEXT | `YYYY-MM-DD`, tanggal ekonomi untuk Laba Rugi dan Neraca |
| `tanggal_kas` | TEXT | `YYYY-MM-DD`, tanggal kas untuk Arus Kas; NULL bila tidak menyentuh Kas/Bank |
| `waktu_posting` | TEXT | ISO lokal |
| `tipe_sumber` | TEXT | CHECK: `penjualan`, `hpp_penjualan`, `pembelian`, `pembayaran_utang`, `potongan_retur_pbf`, `penyesuaian_batal`, `piutang`, `pelunasan_piutang`, `retur_penjualan`, `hpp_retur`, `void_penjualan`, `void_hpp`, `opname`, `pemusnahan`, `pemakaian_internal`, `penarikan_recall`, `batal_faktur_pbf`, `beban`, `modal`, `prive`, `aset_tetap`, `saldo_awal`, `koreksi` |
| `sumber_id` | TEXT | id dokumen sumber, boleh NULL untuk jurnal manual |
| `kunci_idempoten` | TEXT | UNIQUE, format `<tipe_sumber>:<sumber_id>:<peran>` |
| `jurnal_asal_id` | TEXT | FK `jurnal(id)`, wajib untuk `koreksi` dan pembalik |
| `keterangan` | TEXT | teks bebas |
| `no_bukti` | TEXT | nomor bukti untuk jurnal manual |
| `jumlah_baris` | INTEGER | CHECK `>= 2`; harus sama dengan baris nyata |
| `total_debit`, `total_kredit` | INTEGER | CHECK `>= 0` dan `total_debit = total_kredit` |
| `dibuat_oleh` | TEXT | id pengguna |
| `source_device_id`, `synced_at`, `created_at` | TEXT | pola sync yang ada |

**`jurnal_baris`**

| Kolom | Tipe | Aturan |
| :--- | :--- | :--- |
| `id` | TEXT | PK |
| `jurnal_id` | TEXT | FK `jurnal(id)` |
| `akun_id` | TEXT | FK `akun(id)` |
| `debit`, `kredit` | INTEGER | `>= 0`, CHECK tepat satu sisi `> 0` |
| `memo` | TEXT | keterangan baris |
| `urutan` | INTEGER | urutan tampil |

Konstrain jumlah baris: `AFTER INSERT` pada `jurnal_baris` menolak baris ke-N+1 bila `jumlah_baris` kepala hanya N. Sebelum commit, aplikasi menghitung ulang jumlah baris dan membandingkan dengan `jumlah_baris`; bila tidak sama, rollback. Tes menyapu seluruh jurnal dan gagal bila ada yang tidak sama.

**`periode_akuntansi`**

| Kolom | Tipe | Aturan |
| :--- | :--- | :--- |
| `id` | TEXT | PK |
| `kode` | TEXT | UNIQUE, `YYYY-MM` |
| `tanggal_awal`, `tanggal_akhir` | TEXT | `YYYY-MM-DD` |
| `status` | TEXT | CHECK: `terbuka`, `menunggu_konfirmasi`, `ditutup` |
| `diminta_tutup_pada`, `ditutup_pada`, `ditutup_oleh` | TEXT | diisi saat proses tutup |
| `created_at` | TEXT | |

**`periode_tutup_konfirmasi`**

| Kolom | Tipe | Aturan |
| :--- | :--- | :--- |
| `periode_id` | TEXT | FK, bagian dari PK `(periode_id, device_id)` |
| `device_id` | TEXT | bagian PK |
| `status` | TEXT | CHECK: `menunggu`, `setuju`, `tolak` |
| `outbox_kosong` | INTEGER | 1 bila antrean outbox perangkat itu kosong |
| `konfirmasi_pada` | TEXT | |
| `created_at` | TEXT | |

**`saldo_awal_akun`**

| Kolom | Tipe | Aturan |
| :--- | :--- | :--- |
| `id` | TEXT | PK |
| `akun_id` | TEXT | FK, UNIQUE per akun selama status `final` |
| `tanggal_bukti` | TEXT | `YYYY-MM-DD` |
| `nominal` | INTEGER | `>= 0`, mengikuti `saldo_normal` akun |
| `no_bukti` | TEXT | wajib, mis. berita acara atau saldo rekening |
| `keterangan` | TEXT | |
| `status` | TEXT | CHECK: `draft`, `final` |
| `dibekukan_pada` | TEXT | diisi saat final |
| `created_at`, `updated_at` | TEXT | |

**`jurnal_manual_draf`** (sebelum otorisasi kedua)

| Kolom | Tipe | Aturan |
| :--- | :--- | :--- |
| `id` | TEXT | PK |
| `template` | TEXT | CHECK: `beban`, `modal`, `prive`, `aset_tetap`, `koreksi` |
| `akun_debit_id`, `akun_kredit_id` | TEXT | FK `akun(id)`, wajib berbeda |
| `nominal` | INTEGER | `> 0` |
| `tanggal` | TEXT | `YYYY-MM-DD` |
| `no_bukti`, `keterangan` | TEXT | wajib untuk `koreksi` |
| `jurnal_asal_id` | TEXT | FK `jurnal(id)`, wajib untuk `koreksi` |
| `status` | TEXT | CHECK: `menunggu_otorisasi`, `disetujui`, `ditolak` |
| `dibuat_oleh`, `disetujui_oleh` | TEXT | wajib berbeda |
| `disetujui_pada`, `jurnal_id` | TEXT | `jurnal_id` diisi setelah diposting |
| `source_device_id`, `created_at` | TEXT | |

Trigger append-only: `jurnal`, `jurnal_baris`, `saldo_awal_akun` yang sudah `final` menolak UPDATE dan DELETE. `saldo_awal_akun` status `draft` masih boleh diedit sebelum dibekukan. `jurnal_manual_draf` boleh diedit selama `menunggu_otorisasi`; setelah `disetujui` atau `ditolak`, immutable.

**Siklus `saldo_awal_akun`**:

1. `draft`: baris boleh ditambah, diedit, dan dihapus. Belum menjadi jurnal, belum masuk laporan, dan tombol Final terkunci sampai total debit = total kredit dan semua `no_bukti` terisi.
2. `final`: aplikasi menulis jurnal `saldo_awal` bertanggal `tanggal_bukti` dan mengisi `dibekukan_pada` dalam transaksi yang sama. Setelah itu trigger `trg_saldo_awal_final_no_update` menolak UPDATE dan `trg_saldo_awal_final_no_delete` menolak DELETE, termasuk perubahan nominal, tanggal bukti, dan status. Koreksi hanya lewat jurnal koreksi di periode terbuka dengan `jurnal_asal_id`.
3. Tidak ada jalur "batal final". Bila saldo awal salah, buat jurnal koreksi; baris asal tetap tersimpan sebagai jejak audit.

### 4.4 Bagan akun awal (seed, `is_sistem = 1`)

| Kode | Nama | Tipe | Saldo normal |
| :--- | :--- | :--- | :--- |
| 1-1000 | Kas | aset | debit |
| 1-1100 | Bank dan QRIS | aset | debit |
| 1-1200 | Piutang Usaha | aset | debit |
| 1-1300 | Persediaan Obat | aset | debit |
| 1-1400 | PPN Masukan | aset | debit |
| 1-1500 | Aset Tetap | aset | debit |
| 2-1000 | Utang PBF | kewajiban | kredit |
| 2-1100 | PPN Keluaran | kewajiban | kredit |
| 2-1200 | Utang Lain | kewajiban | kredit |
| 2-1300 | Saldo Pelanggan / Credit Note | kewajiban | kredit |
| 3-1000 | Modal Pemilik | ekuitas | kredit |
| 3-1100 | Prive | ekuitas | debit |
| 3-2000 | Saldo Awal / Laba Ditahan | ekuitas | kredit |
| 4-1000 | Penjualan Obat | pendapatan | kredit |
| 4-1100 | Tuslah dan Embalase | pendapatan | kredit |
| 4-1200 | Retur Penjualan | pendapatan | debit (kontra) |
| 4-1300 | Diskon Penjualan | pendapatan | debit (kontra) |
| 4-1400 | Pembulatan Penjualan | pendapatan | kredit |
| 5-1000 | HPP Penjualan | hpp | debit |
| 6-1000 | Beban Gaji | beban | debit |
| 6-1100 | Beban Sewa | beban | debit |
| 6-1200 | Beban Listrik dan Air | beban | debit |
| 6-1300 | Beban Operasional Lain | beban | debit |
| 6-1400 | Beban Pemakaian Internal | beban | debit |
| 7-1000 | Pendapatan Lain | pendapatan_lain | kredit |
| 7-1100 | Selisih Lebih Stok Opname | pendapatan_lain | kredit |
| 8-1000 | Beban Lain | beban_lain | debit |
| 8-1100 | Selisih Kurang Stok Opname | beban_lain | debit |
| 8-1200 | Beban Susut dan Pemusnahan | beban_lain | debit |
| 8-1300 | Beban Pajak dan Administrasi | beban_lain | debit |

Owner boleh menambah sub-akun di bawah `6-xxxx` dan `8-xxxx`. Akun `is_sistem` tidak boleh dihapus atau diubah tipenya.

### 4.5 Rumus bersama: DPP bersih, alokasi proporsional, dan toleransi

**DPP bersih nota** (satu rumus, dipakai untuk penjualan, retur, void, dan PPN):

```text
DPP_nota   = subtotal_item - diskon_nota
Pajak_nota = pajak_nominal      (hanya bila mode_pkp = 1; non-PKP selalu 0)
Tuslah     = tuslah_embalase
Pembulatan = pembulatan_nominal (bisa positif atau negatif)
total_bayar = DPP_nota + Pajak_nota + Tuslah + Pembulatan
```

`subtotal_item` sudah bersih diskon per item. PPN tidak masuk DPP. Tuslah tidak masuk DPP. Pembulatan tidak masuk DPP.

**Alokasi per item** untuk retur dan void:

```text
diskon_nota_i    = diskon_nota * subtotal_item_i / SUM(subtotal_item)     (largest remainder, total tepat)
DPP_i            = subtotal_item_i - diskon_item_i - diskon_nota_i
Pajak_i          = Pajak_nota * DPP_i / DPP_nota                          (largest remainder)
Tuslah_i         = Tuslah * DPP_i / DPP_nota                              (largest remainder)
Pembulatan_i     = Pembulatan * DPP_i / DPP_nota                          (largest remainder, bertanda)
Neto_i           = DPP_i + Pajak_i + Tuslah_i + Pembulatan_i
```

`SUM(Neto_i) = total_bayar` harus tepat. Alokasi memakai `BigInt` dan largest remainder dengan urutan deterministik (baris item, lalu batch). Residual maksimum 1 Rupiah per dokumen; lebih dari itu, posting ditolak sebagai bug, bukan ditoleransi.

**Alokasi retur per qty** (retur sebagian):

```text
DPP_retur_i     = DPP_i * qty_retur_i / qty_dasar_i
Pajak_retur_i   = Pajak_i * qty_retur_i / qty_dasar_i
Tuslah_retur_i  = Tuslah_i * qty_retur_i / qty_dasar_i
Pembulatan_retur_i = Pembulatan_i * qty_retur_i / qty_dasar_i
Neto_retur_i    = DPP_retur_i + Pajak_retur_i + Tuslah_retur_i + Pembulatan_retur_i
total_nilai_retur = SUM(Neto_retur_i)
```

Semua pembagian memakai `BigInt` largest remainder, total tepat, residual maksimum 1 Rupiah per dokumen. Nilai-nilai ini disimpan ke kolom `dpp_retur`, `ppn_retur`, `tuslah_retur`, `pembulatan_retur` pada `retur_penjualan`; `total_nilai_retur` tetap jumlahnya.

Contoh alokasi yang bisa diuji: nota dengan 3 item `subtotal_item` 1, 2, 3 (total 6), `diskon_nota` 2, `pajak_nominal` 1, `tuslah_embalase` 3, `pembulatan_nominal` -1. Maka `DPP_nota = 4`, `Pajak_nota = 1`, `Tuslah = 3`, `Pembulatan = -1`, `total_bayar = 7`. Alokasi proporsional per item memakai `BigInt` largest remainder dan menghasilkan `DPP` 1, 1, 2; `Pajak` 0, 0, 1; `Tuslah` 1, 1, 1; `Pembulatan` 0, 0, -1; `Neto` 2, 2, 3. Jumlah `Neto` tepat 7 dan tidak ada Rupiah yang hilang.

### 4.6 Aturan posting per dokumen

| Dokumen | Debit | Kredit | Kunci idempoten |
| :--- | :--- | :--- | :--- |
| Penjualan lunas | Kas atau Bank sebesar `total_bayar`; Diskon Penjualan sebesar `diskon_nota`; Pembulatan (bila negatif) | Penjualan sebesar `subtotal`; Tuslah sebesar `tuslah_embalase`; PPN Keluaran sebesar `pajak_nominal`; Pembulatan (bila positif) | `penjualan:<id>:pendapatan` |
| HPP penjualan | HPP Penjualan | Persediaan Obat | `penjualan:<id>:hpp` |
| Penjualan tempo | Piutang Usaha sebesar `total_bayar`; Diskon dan Pembulatan seperti di atas | Penjualan, Tuslah, PPN Keluaran | `penjualan:<id>:pendapatan` |
| Pelunasan piutang | Kas atau Bank | Piutang Usaha | `piutang_pembayaran:<id>` |
| Pembelian tunai (diposting) | Persediaan sebesar DPP bersih; PPN Masukan bila PKP | Kas atau Bank | `pembelian:<id>:perolehan` |
| Pembelian tempo (diposting) | Persediaan sebesar DPP bersih; PPN Masukan bila PKP | Utang PBF | `pembelian:<id>:perolehan` |
| Pembayaran utang PBF | Utang PBF | Kas atau Bank | `pembelian_pembayaran:<id>` |
| Potongan retur PBF | Utang PBF | Persediaan sebesar biaya batch yang diretur | `potongan_retur:<id>` |
| Penyesuaian batal utang PBF | Utang PBF | Persediaan bila terkait retur; Pendapatan Lain bila penghapusan murni | `penyesuaian_batal:<id>` |
| Retur pelanggan | Retur Penjualan `dpp_retur`; PPN Keluaran `ppn_retur`; Tuslah `tuslah_retur`; Pembulatan (bila positif) | Piutang `nilai_potong_piutang`; Kas/Bank `nilai_refund`; Pembulatan (bila negatif) | `retur:<id>:nilai` |
| HPP retur | Persediaan sebesar HPP batch yang kembali | HPP Penjualan | `retur:<id>:hpp` |
| Void penjualan | Kebalikan penuh baris penjualan asal | Kebalikan sisi bayar: Piutang dibatasi `sisa_piutang`, sisanya Kas/Bank atau Saldo Pelanggan | `void:<id>:pendapatan` |
| Void HPP | Persediaan | HPP Penjualan | `void:<id>:hpp` |
| Opname lebih | Persediaan | Selisih Lebih Stok Opname | `opname:<id>:<item_id>` |
| Opname kurang | Selisih Kurang Stok Opname | Persediaan | `opname:<id>:<item_id>` |
| Pemusnahan | Beban Susut dan Pemusnahan | Persediaan sebesar biaya batch | `pemusnahan:<mutasi_id>` |
| Pemakaian internal | Beban Pemakaian Internal | Persediaan sebesar biaya batch | `pemakaian_internal:<mutasi_id>` |
| Penarikan recall diganti PBF | Utang PBF | Persediaan sebesar biaya batch | `penarikan_recall:<mutasi_id>` |
| Penarikan recall tunai | Kas atau Bank | Persediaan sebesar biaya batch | `penarikan_recall:<mutasi_id>` |
| Penarikan recall tanpa ganti | Beban Susut dan Pemusnahan | Persediaan sebesar biaya batch | `penarikan_recall:<mutasi_id>` |
| Pembatalan faktur pembelian terposting | Kebalikan penuh jurnal pembelian asal | Kebalikan penuh | `batal_faktur:<id>` |
| Beban manual | Akun beban pilihan | Kas atau Bank | `beban:<id>` |
| Setoran modal | Kas atau Bank | Modal Pemilik | `modal:<id>` |
| Prive | Prive | Kas atau Bank | `prive:<id>` |
| Beli aset tetap | Aset Tetap | Kas, Bank, atau Utang Lain | `aset:<id>` |
| Saldo awal | Sesuai saldo normal tiap akun | Saldo Awal / Laba Ditahan sebagai penyeimbang | `saldo_awal:<akun_id>` |

Aturan tambahan:

- **Draft pembelian tidak menjurnal.** Jurnal hanya dibuat saat `status_faktur = 'diposting'`. `draft` dan `dibatalkan` tanpa jurnal.
- **Pembatalan faktur terposting** hanya bila stok masih tersedia untuk dibalik; bila sudah terjual, wajib retur stok dulu. Jurnalnya kebalikan penuh jurnal pembelian asal, termasuk PPN Masukan.
- **PPN Masukan** hanya dibukukan bila `mode_pkp = 1`. Bila non-PKP, PPN masuk ke biaya perolehan persediaan.
- **Pembulatan** hanya dibalik penuh pada void. Pada retur, dibalik proporsional sesuai rumus di atas.
- **`shift_kasir.modal_awal`** tidak dijurnal. Modal shift adalah kas laci untuk kembalian, bukan setoran modal.
- **Penarikan recall** wajib memilih satu dari tiga perlakuan saat input: diganti PBF, tunai, atau tanpa ganti. Bila tidak dipilih, mutasi ditolak.

### 4.7 Retur campuran dan alokasi proporsional

Retur bisa memotong piutang dan mengembalikan uang sekaligus. Aturannya:

```text
nilai_potong_piutang = min(total_nilai_retur, sisa_piutang)
nilai_refund         = total_nilai_retur - nilai_potong_piutang
```

Jurnal retur:

- Debit `Retur Penjualan` sebesar `dpp_retur`.
- Debit `PPN Keluaran` sebesar `ppn_retur` (bila PKP).
- Debit `Tuslah dan Embalase` sebesar `tuslah_retur`.
- Debit `Pembulatan Penjualan` bila `pembulatan_retur > 0`; kredit bila negatif.
- Kredit `Piutang Usaha` sebesar `nilai_potong_piutang`.
- Kredit `Kas` atau `Bank` sebesar `nilai_refund`.
- Jurnal HPP: debit `Persediaan`, kredit `HPP Penjualan` sebesar HPP batch yang kembali.

Contoh campuran: nota tempo sisa piutang 100.000, retur total 150.000. Potong piutang 100.000, refund 50.000 ke kas. Jurnal: Dr Retur 150.000, Cr Piutang 100.000, Cr Kas 50.000. Bila retur hanya 80.000: Dr Retur 80.000, Cr Piutang 80.000, tanpa refund.

Retur pada nota tunai tidak memotong piutang; seluruh nilai refund ke Kas/Bank sesuai `metode_refund`.

### 4.8 Void dan hubungannya dengan retur serta pembayaran

- **Void nota tanpa pembayaran piutang**: jurnal void adalah cermin persis dari jurnal penjualan dan HPP. Setiap baris dibalik debit/kredit dengan akun yang sama. Pembaruan `dibatalkan_pada` dan `status_bayar` harus dalam satu UPDATE yang sama, karena trigger immutable menolak perubahan berikutnya.
- **Kondisi void yang sudah ditegakkan kode hari ini**: void hanya untuk transaksi `selesai`; void ditolak bila sudah ada retur; void Tempo ditolak bila sudah ada pembayaran piutang. Perluasan di bawah melonggarkan satu kasus saja.
- **Void setelah pelunasan atau pembayaran sebagian**: saat ini ditolak oleh kode. Brief ini mengusulkan dibolehkan dengan aturan berikut: sisi penjualan tetap dibalik penuh. Sisi piutang dikredit hanya sebesar `sisa_piutang` saat void. Selisihnya dikredit ke `Kas` atau `Bank` (refund) atau ke `Saldo Pelanggan / Credit Note`, sesuai pilihan owner di layar void. Bila sisa piutang 0, seluruh nilai dikembalikan.
- **Void setelah retur**: dilarang. Status `retur_sebagian` atau `retur_penuh` menolak void. Sisa barang masih bisa diretur, bukan di-void.
- **Retur setelah void**: dilarang. Status `dibatalkan` menolak retur.
- **Void selalu memakai `tanggal` void**, bukan tanggal nota asal. Laba periode lama tidak berubah; periode berjalan yang menanggung pembalikan.
- **Void tidak boleh menghapus nota, retur, atau pembayaran.** Semua tetap append-only.

### 4.9 Pemakaian internal, recall, pembatalan faktur, dan penyesuaian batal

- **Pemakaian internal**: barang dipakai di dalam apotek (contoh: disuling, dipakai demo). Jurnal: debit `Beban Pemakaian Internal`, kredit `Persediaan` sebesar biaya batch. Qty tetap dari `mutasi_stok`; tidak mengubah harga jual.
- **Penarikan recall**: barang ditarik dari rak. Tiga pilihan:
  - diganti PBF: debit `Utang PBF`, kredit `Persediaan`;
  - diganti tunai: debit `Kas` atau `Bank`, kredit `Persediaan`;
  - tanpa penggantian: debit `Beban Susut dan Pemusnahan`, kredit `Persediaan`.
  Nilai memakai biaya batch, bukan harga jual.
- **Pembatalan faktur pembelian**: faktur `draft` tidak punya jurnal, jadi tidak ada yang dibalik. Faktur `diposting` yang dibatalkan membalik penuh jurnal pembelian asal (Persediaan, PPN Masukan, Utang/Kas). Syarat: stok masih cukup untuk dibalik.
- **Penyesuaian batal utang PBF** (`penyesuaian_batal`): debit `Utang PBF`. Kredit `Persediaan` bila terkait retur, atau `Pendapatan Lain` bila penghapusan murni. Wajib alasan dan persetujuan APJ.
- Semua kasus di atas tetap append-only dan ber-idempoten dengan `mutasi_stok.id` atau id dokumen.

### 4.10 Cutoff laporan periode tertutup

Dua tanggal dipakai untuk dua laporan yang berbeda, supaya tidak ambigu:

| Laporan | Tanggal pembanding | Alasan |
| :--- | :--- | :--- |
| Laba Rugi | `jurnal.tanggal` | Akrual: kapan ekonomi terjadi. |
| Neraca | `jurnal.tanggal` | Posisi per tanggal. |
| Arus Kas | `jurnal.tanggal_kas` | Basis kas: kapan uang berpindah. |

Aturan cutoff:

- Periode ditutup dengan `ditutup_pada` (timestamp). Jurnal baru yang `tanggal` atau `tanggal_kas` jatuh di periode `ditutup` ditolak.
- Jurnal yang dibuat sebelum `ditutup_pada` tetap sah meski `waktu_posting` mendekati batas. Yang menentukan adalah tanggal ekonomi/kas, bukan jam posting.
- Jurnal telat dari perangkat lain yang `tanggal`-nya jatuh di periode tertutup tidak diposting diam-diam. Masuk `sync_konflik` dengan jenis `periode_tertutup`.
- **Laba berjalan** = penjumlahan akun laba rugi untuk semua jurnal dengan `tanggal_mulai <= tanggal <= tanggal_laporan`. **Laba periode** = jurnal dalam rentang periode. Keduanya memakai definisi `tanggal` yang sama, jadi tidak ada laba yang berpindah periode diam-diam.

### 4.11 Nomor jurnal dan atomisitas

- PK jurnal memakai UUID agar aman dibuat offline di dua perangkat.
- `nomor_jurnal` hanya nomor tampil: `JU-YYYY-MM-<kode_perangkat>-<urutan>`. `kode_perangkat` diambil dari `source_device_id` atau kode pendek di pengaturan. Urutan per perangkat per bulan.
- Bila urutan perangkat reset, generator memulai dari nomor tertinggi yang ada untuk perangkat itu, lalu menambah 1. `UNIQUE(nomor_jurnal)` menahan tabrakan; bila tetap tabrakan, posting ditolak dan diulang dengan urutan baru, bukan menimpa.
- Kepala dan baris ditulis dalam satu transaksi. `jumlah_baris` dinyatakan di kepala; trigger menolak baris lebih; aplikasi menolak commit bila baris kurang.
- Kunci idempoten bersifat unik. Sync yang memainkan event yang sama akan mendapat konflik unik dan diabaikan, bukan membuat jurnal kedua.

## 5. Definisi laporan

Semua laporan membaca `jurnal` + `jurnal_baris` + `akun`. Tabel dokumen hanya dipakai untuk drilldown dan pemeriksaan silang.

### 5.1 Laba Rugi (akrual, per periode)

Baris:

1. Penjualan bruto = total kredit akun `4-1000`.
2. Diskon penjualan = total debit akun `4-1300`.
3. Retur penjualan = total debit akun `4-1200`.
4. Penjualan neto = 1 - 2 - 3.
5. Tuslah dan embalase = total kredit `4-1100`.
6. Pembulatan = kredit - debit `4-1400`.
7. Pendapatan neto = 4 + 5 + 6.
8. HPP = total debit `5-1000` - total kredit `5-1000` (kredit muncul dari retur atau void).
9. Laba kotor = 7 - 8.
10. Beban operasional = total debit tiap akun `6-xxxx`.
11. Laba operasi = 9 - 10.
12. Pendapatan lain = `7-xxxx`; beban lain = `8-xxxx`.
13. Laba bersih = 11 + 12 - beban lain.

Perlakuan khusus:

- **Tempo**: pendapatan diakui saat penjualan, bukan saat pelunasan. Pelunasan piutang hanya mengubah kas dan piutang.
- **Retur**: mengurangi pendapatan pada tanggal retur, bukan tanggal nota asal. Barang kembali menambah persediaan dan membalik HPP. PPN, diskon, tuslah, dan pembulatan dibalik proporsional sesuai Bagian 4.5.
- **Void**: membalik penjualan dan HPP penuh pada tanggal void. Nota asal tetap ada. Void setelah pembayaran memakai aturan Bagian 4.8.
- **PPN**: tidak masuk pendapatan. PPN Keluaran adalah kewajiban. Non-PKP tidak punya PPN keluaran.
- **Pemakaian internal** dan **recall** masuk beban, bukan pendapatan.
- **Laba bersih** tidak dipindah ke laba ditahan lewat jurnal penutup. Neraca menghitung laba berjalan sebagai akumulasi `4-xxxx`, `5-xxxx`, `6-xxxx`, `7-xxxx`, `8-xxxx` sejak tanggal mulai.

Ambang materialitas dipakai untuk menilai HPP batch tanpa biaya dan selisih subledger. **Definisi `laba_bersih_periode`**: laba bersih periode **sebelum beban pajak penghasilan**, yaitu total `4-xxxx` (pendapatan neto) dikurangi total `5-xxxx` (HPP), `6-xxxx` (beban), `7-xxxx` (pendapatan/beban lain), dan `8-xxxx` (pajak PPN bukan bagian dari ini; PPN Keluaran adalah kewajiban, bukan beban). Nilai ambang = `laba_bersih_periode * ambang_materialitas_persen ~/ 100`, default 2%.

### 5.2 Arus Kas (basis kas, per periode)

Sumber: semua baris jurnal yang menyentuh akun `1-1000` (Kas) dan `1-1100` (Bank dan QRIS), dipisah per akun dan memakai `tanggal_kas`.

Klasifikasi:

| Kategori | Isi |
| :--- | :--- |
| Operasi | Penerimaan penjualan tunai dan non-tunai, pelunasan piutang, pembayaran utang PBF, pembayaran beban, refund retur, PPN dibayar, refund void |
| Investasi | Pembelian aset tetap |
| Pendanaan | Setoran modal, prive |

Baris laporan: saldo awal kas dan bank, arus masuk per kategori, arus keluar per kategori, arus kas bersih, saldo akhir. Kolom terpisah: Tunai, Non-tunai, Total.

- Penerimaan penjualan memakai `total_bayar` yang benar-benar masuk kas atau bank. Untuk tempo, tidak ada arus kas sampai pelunasan.
- Retur dengan `metode_refund` tunai mengurangi kas; refund ke piutang tidak mengurangi kas.
- Void setelah pembayaran: refund mengurangi kas; credit note tidak mengurangi kas.
- Modal awal shift tidak dihitung sebagai arus kas masuk. Ia perpindahan kas internal.
- Rekonsiliasi shift memakai komponen tunai saja dan mencantumkan `modal_awal`:

```text
kas_tunai_harus = modal_awal
                 + penerimaan tunai
                 - refund retur tunai
                 - refund void tunai
                 + pelunasan piutang tunai
                 - setoran ke bank (bila ada)
```

Bandingkan dengan `kas_fisik` dan tampilkan `selisih_kas`. Selisih ditampilkan sebagai peringatan, bukan koreksi otomatis.

### 5.3 Neraca (posisi per tanggal)

Aset:

- Kas dan Bank = saldo normal akun `1-1000`, `1-1100` sampai tanggal laporan.
- Piutang Usaha = `1-1200`.
- Persediaan Obat = `1-1300`, dipecah tampilan menjadi layak jual, karantina, dan total. Pecahan berasal dari saldo batch di `mutasi_stok`, nilainya dari jurnal.
- PPN Masukan = `1-1400`.
- Aset Tetap = `1-1500`.
- Total aset.

Kewajiban:

- Utang PBF = `2-1000`.
- PPN Keluaran = `2-1100`.
- Utang Lain = `2-1200`.
- Saldo Pelanggan / Credit Note = `2-1300`.
- Total kewajiban.

Ekuitas:

- Modal Pemilik = `3-1000`.
- Prive = `3-1100` (pengurang).
- Saldo Awal / Laba Ditahan = `3-2000`.
- Laba berjalan = penjumlahan akun pendapatan, kontra pendapatan, HPP, beban, pendapatan lain, dan beban lain sejak tanggal mulai sampai tanggal laporan.
- Total ekuitas.

Pemeriksaan: Total aset = Total kewajiban + Total ekuitas. Bila selisih bukan 0, tampilkan "Selisih neraca" dan blokir ekspor sampai dijelaskan. Selisih berarti ada jurnal tidak seimbang atau data rusak, bukan pembulatan.

Pemeriksaan silang (diagnostik, tidak mengubah angka):

- Nilai persediaan jurnal dibandingkan Σ(qty batch saldo × biaya batch sesuai kebijakan PPN). Selisih ditampilkan dan dibandingkan dengan ambang.
- Saldo piutang jurnal dibandingkan `SUM(piutang.sisa_piutang)`.
- Saldo utang jurnal dibandingkan sisa utang PBF dari `pembelian` + `pembelian_pembayaran`.
- Pecahan layak jual dan karantina dihitung masing-masing `qty × biaya batch per status`; totalnya dibandingkan dengan saldo jurnal. Selisih ditampilkan per status.
- Bila selisih lebih besar dari ambang materialitas, neraca diberi label "Perlu rekonsiliasi subledger" dan blokir ekspor final serta tutup buku. Bila dalam ambang, tampil sebagai "dalam ambang materialitas" dan laporan tetap bisa diekspor.

Label **Parsial** dipakai bila salah satu kondisi terukur ini ada:

1. Saldo awal belum final.
2. Belum ada jurnal beban non-kasir sama sekali (`tipe_sumber = 'beban'` kosong).
3. Ada selisih subledger di atas ambang.
4. Ada jurnal dengan `jumlah_baris` tidak sama dengan baris nyata (itu bug; perbaiki dulu).

Label "COA belum lengkap" dihapus karena tidak terukur. Kecukupan COA dicek dengan tes: jumlah akun seed harus lengkap, semua `akun_id` pada baris valid, dan tidak ada baris tanpa akun. Bila tes gagal, itu bug build, bukan label laporan.

## 6. Periode, tanggal, dan koreksi

- Tanggal laporan memakai tanggal lokal perangkat seperti yang sudah tersimpan di kolom teks ISO. Tidak ada konversi zona waktu.
- Periode inklusif: `tanggal_awal` 00:00 sampai `tanggal_akhir` 23:59:59.999. Perbandingan memakai 10 karakter pertama tanggal.
- `periode_akuntansi` dibuat otomatis saat jurnal pertama di bulan itu, atau saat owner membuka periode.
- Tutup buku hanya untuk peran APJ. Syarat:
  1. Semua jurnal seimbang dan jumlah baris sama dengan kepala.
  2. Tidak ada saldo awal `draft`.
  3. Tidak ada shift `buka`.
  4. Semua perangkat aktif mengirim konfirmasi `setuju` di `periode_tutup_konfirmasi` dan outboxnya kosong.
- Alur tutup: APJ meminta tutup, status periode jadi `menunggu_konfirmasi`; setiap perangkat mengirim konfirmasi; bila semua setuju, status `ditutup`. Satu perangkat `tolak` atau offline tanpa konfirmasi membatalkan permintaan.
- Jurnal dengan tanggal di periode `ditutup` ditolak. Koreksi setelah tutup memakai tanggal periode terbuka pertama, `jurnal_asal_id`, dan alasan wajib.
- Koreksi idempoten: `kunci_idempoten = koreksi:<jurnal_asal_id>:<periode_tujuan>`. Duplikat diabaikan.
- Konflik `periode_tertutup`: jurnal telat ditahan di `sync_konflik`. APJ memilih periode tujuan dari daftar periode terbuka. Bila periode tujuan juga sudah ditutup, pilih periode terbuka berikutnya. Bila tidak ada periode terbuka, buka periode baru. Resolusi tercatat, bukan diposting diam-diam.
- Bila dua koreksi untuk jurnal asal yang sama datang bersamaan, yang `created_at` lebih awal menang; yang lain diabaikan sebagai duplikat.
- Laporan periode tertutup boleh dibuka ulang sebagai tampilan baca-saja, tanpa menulis ulang jurnal.

## 7. HPP, PPN, dan valuasi persediaan

Kebijakan final owner (K1): **FIFO per batch, biaya perolehan batch yang keluar sesuai FEFO**. Rata-rata tertimbang tidak dipakai. Keputusan ini sudah final; tidak ada lagi cabang rata-rata di brief.

- HPP satu baris penjualan = Σ(`transaksi_item_batch.qty_dasar` × biaya satuan dasar batch).
- Biaya batch diambil dari `batch_obat.harga_beli_satuan_dasar`, yang diisi dari `pembelian_item.hpp_satuan_dasar` saat penerimaan.
- **Kebijakan PPN untuk persediaan** (satu kebijakan, dipilih berdasarkan `mode_pkp`):
  - **PKP**: persediaan dinilai DPP bersih tanpa PPN. `ppn_satuan_dasar` disimpan terpisah. HPP = `hpp_tanpa_ppn = hpp_satuan_dasar - ppn_satuan_dasar`. PPN Masukan diakui sebagai aset.
- **Pilihan subledger vs jurnal (final)**: apotek PKP memakai valuasi persediaan **DPP bersih tanpa PPN** di jurnal. Nilai eksklusif-PPN dihitung dan disimpan per batch lewat kolom baru `ppn_satuan_dasar` dan `hpp_tanpa_ppn` di `batch_obat` dan `pembelian_item`; `mutasi_stok` tidak diubah dan tetap mencatat qty saja. `hpp_satuan_dasar` tetap tersimpan sebagai biaya total, jadi nilai faktur dan data lama tetap bisa ditelusuri. Dengan satu kebijakan ini, jurnal Persediaan dan subledger batch hanya bisa selisih maksimal 1 Rupiah (pembulatan), dan selisih itu dinilai dengan ambang materialitas.
  - **Retur membalik PPN proporsional sesuai kebijakan ini**: `ppn_retur` dibagi proporsional per baris retur dari `ppn_satuan_dasar` batch yang kembali, dengan `BigInt` largest remainder sehingga `dpp_retur + ppn_retur + tuslah_retur + pembulatan_retur = total_nilai_retur` tepat. Non-PKP memakai kebijakan PPN-inklusif: seluruh nilai retur masuk `dpp_retur`, `ppn_retur = 0`.
  - **Non-PKP**: PPN masuk biaya perolehan. HPP = `hpp_satuan_dasar` (sudah termasuk PPN). Tidak ada akun PPN Masukan.
  - `hpp_satuan_dasar` tetap tersimpan sebagai biaya total per satuan, supaya data lama dan nilai faktur tetap bisa ditelusuri.
- Batch tanpa biaya (0) dihitung 0 dan dihitung sebagai baris "HPP belum tersedia". Laporan menampilkan jumlah baris, qty, dan nilai HPP yang hilang. Bila nilai hilang lebih besar dari ambang materialitas, laba berlabel "HPP tidak lengkap" dan tutup buku diblokir. Bila dalam ambang, tampil sebagai "dalam ambang materialitas".
- Valuasi persediaan = Σ(qty saldo batch × biaya batch sesuai kebijakan PPN), dipisah layak jual dan karantina. Batch kedaluwarsa tetap dinilai sampai dimusnahkan, tetapi ditandai "ED lewat".
- Toleransi pembulatan: alokasi harus total tepat dengan `BigInt` largest remainder. Residual maksimum 1 Rupiah per dokumen atau per batch. Lebih dari itu, posting ditolak sebagai bug. Selisih subledger memakai ambang materialitas, bukan toleransi pembulatan.
- Tidak memakai `obat.harga_beli_referensi` sebagai HPP. Kolom itu hanya referensi input.
- PPN Masukan pada pembelian hanya dibukukan bila `mode_pkp = 1`. Non-PKP memasukkan PPN ke persediaan. Ini satu kebijakan, dipakai sama untuk HPP, valuasi, dan diagnostik, sehingga jurnal Persediaan tidak selisih sebesar PPN.
- Penurunan nilai persediaan tidak dibuat otomatis di MVP. Batch ED dekat tetap dinilai biaya perolehan sampai dimusnahkan, diretur, atau dipakai internal; penurunan hanya terjadi lewat mutasi itu.

## 8. Saldo awal dan label parsial

- Owner mengisi saldo awal per akun dengan tanggal bukti dan nomor bukti (rekening koran, berita acara stok, daftar aset).
- Total debit dan kredit saldo awal harus seimbang. Bila belum, status tetap `draft` dan tombol final terkunci.
- Saat final, aplikasi membuat jurnal `saldo_awal` bertanggal `tanggal_bukti`, membekukan baris saldo awal, dan menetapkan `tanggal_mulai_pembukuan`.
- Setelah beku, koreksi saldo awal hanya lewat jurnal koreksi di periode terbuka, bukan edit baris.
- Data sebelum `tanggal_mulai_pembukuan` ditandai "pra-pembukuan" di daftar dokumen dan tidak masuk laporan.
- Tanpa saldo awal final, ketiga laporan tetap bisa dibuka dengan label "Parsial (saldo awal belum ada)" dan hanya menampilkan mutasi sejak data pertama yang dijurnal.
- Belum ada beban non-kasir tercatat juga membuat label "Parsial (beban belum lengkap)", meski saldo awal sudah final.

## 9. Layar dan alur

```text
Keuangan
  Laporan
    Laba Rugi        periode, baris, drilldown, ekspor CSV
    Arus Kas         periode, tunai/non-tunai/total, rekonsiliasi shift, ekspor CSV
    Neraca           tanggal, aset/kewajiban/ekuitas, cek seimbang, ekspor CSV
  Pembukuan
    Saldo Awal       isi per akun, pratinjau seimbang, final & beku (APJ)
    Jurnal Manual    template beban, modal, prive, aset tetap, koreksi + otorisasi kedua
    Daftar Jurnal    filter tanggal/tipe, detail baris, tautan dokumen
    Tutup Buku       daftar periode, minta tutup, konfirmasi perangkat, status
  Pengaturan         ambang materialitas (1%, 2%, 5%, isian sendiri; default 2%)
```

Detail layar:

- **Laba Rugi**: pemilih periode (bulan ini, bulan lalu, rentang pilih), badge status (Final/Parsial), tiap baris bisa dibuka menjadi daftar jurnal dan dokumen sumber. Ekspor CSV memuat baris laporan, nilai, akun, tanggal, nomor dokumen, dan sumber.
- **Arus Kas**: pemilih periode, tab Tunai/Non-tunai/Total, kartu saldo awal dan akhir, tabel arus per kategori, peringatan rekonsiliasi shift bila selisih.
- **Neraca**: pemilih tanggal (default hari ini), tiga kolom, badge "Seimbang" atau "Selisih", panel diagnostik subledger, ekspor CSV.
- **Saldo Awal**: daftar akun dengan kolom nominal, tanggal bukti, nomor bukti; total debit/kredit berjalan; tombol Final hanya aktif bila seimbang dan semua bukti terisi.
- **Jurnal Manual**: form bertemplate, bukan jurnal umum bebas. Owner memilih template, akun lawan, nominal, tanggal, nomor bukti, keterangan. Pratinjau baris debit/kredit sebelum simpan. Setelah simpan, status `menunggu_otorisasi`; APJ kedua menyetujui atau menolak. Pembuat tidak bisa menyetujui sendiri.
- **Tutup Buku**: daftar periode dan status, tombol minta tutup, daftar perangkat dan status konfirmasinya, tombol tutup hanya aktif bila semua syarat hijau.
- **Pengaturan**: ambang materialitas dengan pilihan 1%, 2%, 5%, dan isian angka sendiri. Default 2%. Tampilkan contoh nominal ambang dari laba periode terakhir.

Semua layar punya keadaan kosong (belum ada jurnal), memuat, dan galat. Tanpa data, tampilkan penjelasan singkat dan tautan ke Saldo Awal.

## 10. RBAC dan otorisasi kedua

| Peran | Laporan | Saldo Awal | Jurnal Manual | Tutup Buku |
| :--- | :--- | :--- | :--- | :--- |
| apj | lihat + ekspor | isi + final | buat + setujui | minta tutup + konfirmasi |
| apoteker_pendamping | lihat + ekspor | lihat | tidak | konfirmasi tutup |
| ttk | tidak | tidak | tidak | tidak |
| kasir | tidak | tidak | tidak | tidak |

Aturan otorisasi kedua:

- Pembuat jurnal manual tidak bisa menyetujui jurnalnya sendiri.
- Penyetuju wajib APJ dan pengguna berbeda dari pembuat.
- Jurnal manual `menunggu_otorisasi` tidak masuk laporan dan tidak mengubah saldo.
- Penolakan wajib alasan; draf tetap bisa diperbaiki dan diajukan ulang.

## 11. Migrasi dan sinkronisasi

Migrasi v8 ke v9:

1. `onCreate`: buat 6 tabel baru, indeks, trigger, seed COA dengan `INSERT OR IGNORE` per `kode`, tambah kolom `pengaturan_apotek`, `retur_penjualan`, `pembelian_item`, `batch_obat`.
2. `onUpgrade(8, 9)`: urutan wajib, sama seperti pelajaran v8: baca `PRAGMA table_info` tiap tabel, `ALTER TABLE ADD COLUMN` untuk kolom yang belum ada, baru buat tabel baru, trigger, seed, dan backfill. Tidak ada backfill jurnal.
3. `onOpen`: jaring idempoten seperti v8, memastikan tabel, kolom, dan seed COA ada walau `user_version` sudah 9.
4. Backfill retur: `dpp_retur = total_nilai_retur`, `ppn_retur = 0`, `tuslah_retur = 0`, `pembulatan_retur = 0`. Backfill batch: `ppn_satuan_dasar = 0`, `hpp_tanpa_ppn = hpp_satuan_dasar`.
5. Tidak mengubah `mutasi_stok`, `transaksi`, atau `piutang`.
6. Tes migrasi: DB v8 berisi penjualan, retur, pembelian, dan stok dibuka di v9 tanpa kehilangan data, COA lengkap, jurnal kosong, buka ulang idempoten, kolom baru terisi default benar.

Sinkronisasi:

- Tabel baru ikut sync dengan payload append-only: `akun`, `jurnal`, `jurnal_baris`, `periode_akuntansi`, `periode_tutup_konfirmasi`, `saldo_awal_akun`, `jurnal_manual_draf`.
- `id` UUID dan `kunci_idempoten` unik mencegah jurnal ganda saat event yang sama diterapkan dua kali.
- `nomor_jurnal` memakai sufiks perangkat sehingga tidak tabrakan antar perangkat. PK tetap UUID.
- Konflik `akun` diselesaikan per `kode`: akun sistem menang; akun tambahan owner digabung, kode sama dengan nama berbeda dicatat sebagai konflik.
- `periode_akuntansi` bersifat monoton: `terbuka` ke `menunggu_konfirmasi` ke `ditutup`. Penutupan hanya sah setelah semua perangkat aktif mengirim konfirmasi dan outbox kosong.
- Jurnal yang masuk untuk periode tertutup ditahan di `sync_konflik`, tidak diposting. Aturan resolusinya ada di Bagian 6.
- Jurnal manual disinkronkan bersama status otorisasinya; perangkat lain tidak bisa menyetujui ulang jurnal yang sudah disetujui.

## 12. Kriteria terima

1. Setiap jurnal yang ditulis punya total debit = total kredit dan jumlah baris sama dengan `jumlah_baris`; tes menyapu seluruh jurnal dan gagal bila ada yang tidak seimbang atau barisnya tidak cocok.
2. Menjalankan ulang posting dokumen yang sama tidak menambah jurnal (kunci idempoten).
3. Contoh sintetis di bawah menghasilkan Laba Rugi, Arus Kas, dan Neraca persis seperti tabel.
4. Penjualan tempo menambah pendapatan dan piutang, tidak menambah kas. Pelunasan menambah kas dan mengurangi piutang.
5. Retur campuran memotong piutang dulu, lalu refund sisanya; jurnal punya kredit Piutang dan Kredit Kas/Bank sesuai nilai potong dan refund, bukan satu kredit saja.
6. DPP bersih didefinisikan satu rumus untuk semua laporan: `DPP = subtotal_item - diskon_nota`; PPN, tuslah, dan pembulatan tidak masuk DPP. Alokasi PPN, diskon, tuslah, dan pembulatan pada retur memakai rumus proporsional per item; totalnya tepat sama dengan `total_nilai_retur`, residual maksimal 1 Rupiah.
7. Void setelah pelunasan membalik penjualan penuh, membatasi kredit Piutang sebesar `sisa_piutang`, dan mengarahkan sisanya ke refund Kas/Bank atau Saldo Pelanggan.
8. Void setelah retur ditolak; retur setelah void ditolak.
9. Batch tanpa biaya menghasilkan HPP 0 dan masuk hitungan "HPP belum tersedia"; bila nilainya di atas ambang materialitas, laba berlabel "HPP tidak lengkap".
10. Pemakaian internal, penarikan recall (tiga varian), pembatalan faktur terposting, dan `penyesuaian_batal` menghasilkan jurnal yang sesuai Bagian 4.9. Faktur `draft` tidak menjurnal.
11. PKP memisahkan PPN Masukan dan PPN Keluaran; non-PKP memasukkan PPN ke persediaan dan tidak punya akun PPN. Kebijakan ini sama untuk HPP, valuasi, dan diagnostik.
12. Neraca seimbang pada contoh sintetis; selisih subledger ditampilkan sebagai diagnostik dan dibandingkan dengan ambang materialitas.
13. Saldo awal tidak bisa final bila debit ≠ kredit; setelah final, baris tidak bisa diedit.
14. Migrasi v8 ke v9 membuka DB lama tanpa error, kolom baru terisi default, tanpa backfill jurnal.
15. Nomor jurnal dua perangkat tidak tabrakan: PK UUID, nomor tampil `JU-YYYY-MM-<kode_perangkat>-<urutan>`.
16. Tutup buku butuh konfirmasi semua perangkat aktif; satu perangkat menolak atau offline membatalkan permintaan.
17. Koreksi periode tertutup idempoten dan ditahan sebagai konflik `periode_tertutup` sampai APJ memilih periode tujuan.
18. Ambang materialitas bisa diubah owner (1%, 2%, 5%, atau angka sendiri), default 2% dari laba bersih, dan dipakai untuk HPP tidak lengkap, selisih subledger, dan keputusan ekspor/tutup.
19. Rekonsiliasi shift memakai komponen tunai saja dan mencantumkan `modal_awal` dalam rumus kas tunai yang harusnya.
20. Jurnal manual hanya masuk laporan setelah disetujui pengguna APJ kedua; pembuat tidak bisa menyetujui sendiri.
21. RBAC: kasir dan TTK tidak bisa membuka laporan; Apoteker Pendamping tidak bisa membuat jurnal manual atau meminta tutup, hanya konfirmasi.
22. CSV tiap laporan memuat kolom sumber dan nomor dokumen.
23. Semua nominal integer Rupiah; tidak ada `double` di jalur laporan.
24. Semua alokasi memakai `BigInt` largest remainder dengan residual maksimum 1 Rupiah per dokumen; lebih dari itu, posting ditolak.

Contoh sintetis untuk tes (non-PKP, tanpa pajak):

| Kejadian | Dampak |
| :--- | :--- |
| Saldo awal: Kas 5.000.000, Persediaan 3.000.000, Modal 8.000.000 | Neraca seimbang |
| Beli 10 box @ 50.000 tunai | Kas -500.000, Persediaan +500.000 |
| Jual 2 box @ 75.000 tunai | Kas +150.000, Pendapatan +150.000, HPP 100.000, Persediaan -100.000 |
| Jual 1 box @ 75.000 tempo | Piutang +75.000, Pendapatan +75.000, HPP 50.000, Persediaan -50.000 |
| Retur 1 box dari penjualan tunai, refund tunai | Kas -75.000, Pendapatan -75.000, Persediaan +50.000, HPP -50.000 |

Hasil yang diharapkan: pendapatan neto 150.000, HPP 100.000, laba 50.000, kas 4.575.000, persediaan 3.400.000, piutang 75.000, total aset 8.050.000, ekuitas 8.050.000.

Contoh retur campuran untuk tes:

- Nota tempo 150.000, sudah dibayar 50.000, sisa piutang 100.000.
- Retur seluruh nota 150.000: potong piutang 100.000, refund 50.000 ke Kas.
- Jurnal: Dr Retur 150.000, Cr Piutang 100.000, Cr Kas 50.000.
- HPP retur 100.000: Dr Persediaan 100.000, Cr HPP 100.000.

Contoh PKP untuk tes (mode_pkp = 1):

- Beli 10 box @ 55.000 + PPN 5.500/box = 60.500/box.
- Persediaan naik 550.000 (DPP), PPN Masukan 55.000, Kas turun 605.000.
- Jual 2 box @ 82.500 + PPN 8.250/box = 90.750/box: Kas +181.500, Pendapatan 165.000, PPN Keluaran 16.500, HPP 110.000 (`hpp_tanpa_ppn` 55.000 × 2), Persediaan -110.000.

Contoh penyesuaian batal utang PBF untuk tes:

- Faktur PBF 1.100.000 sudah diposting tempo. Faktur dibatalkan tanpa retur barang karena diskon kesepakatan gagal; stok tetap dipakai. Owner mengajukan `penyesuaian_batal` dengan alasan "penghapusan utang karena gagal kesepakatan" dan persetujuan APJ kedua.
- Jurnal: Dr Utang PBF 1.100.000, Cr Pendapatan Lain 1.100.000 (penghapusan murni, tidak terkait retur).
- Bila sebaliknya faktur batal karena barang diretur ke PBF: Dr Utang PBF 1.100.000, Cr Persediaan 1.000.000, Cr PPN Masukan 100.000 (bila PKP), dan stok batch dibalik lewat mutasi yang sama.
- `penyesuaian_batal` tanpa alasan atau tanpa persetujuan APJ ditolak; tidak ada jalur lain yang mengubah Utang PBF.

## 13. Risiko dan batas verifikasi

- **Data historis tidak lengkap**: transaksi sebelum tanggal mulai tidak dibukukan. Laporan awal hanya mencerminkan periode sejak saldo awal, dan harus berlabel parsial.
- **Retur lama tanpa pemisahan PPN**: backfill memasukkan seluruh nilai ke `dpp_retur`. Label "valuasi lama tanpa pemisahan PPN" tampil di diagnostik sampai data lama tidak lagi mempengaruhi periode berjalan.
- **Batch lama tanpa biaya**: HPP 0 dan dihitung sebagai "HPP belum tersedia". Ditandai dan dihitung jumlah barisnya, tidak diklaim akurat.
- **Beban non-kasir**: hanya seakurat yang diinput owner. Tidak ada impor rekening bank di MVP. Belum ada beban non-kasir membuat label Parsial.
- **Aset tetap**: tanpa penyusutan, nilai aset tetap bisa lebih tinggi dari nilai buku sebenarnya.
- **Tutup buku multi-perangkat**: butuh konfirmasi semua perangkat. Jurnal telat ditahan sebagai konflik, bukan diposting diam-diam.
- **Pajak**: hanya PPN masukan dan keluaran. Tidak ada PPh, PPh 21, atau kewajiban pajak lain.
- **Uji perangkat**: build dan tes hanya lewat GitHub Actions. Uji HP fisik dan printer tetap di luar cakupan tahap ini.

## 14. Tidak termasuk MVP

- Jurnal umum bebas untuk semua kombinasi akun (hanya template).
- Impor rekening koran, e-Faktur, atau e-Bupot.
- Penyusutan aset tetap dan amortisasi.
- Laporan arus kas metode tidak langsung.
- Multi-cabang, multi-mata uang, dan konsolidasi.
- Posting ulang massal transaksi sebelum tanggal mulai.
- Laporan PPN masa dan SPT.
- PPh dan kewajiban pajak penghasilan.

## 15. Urutan implementasi setelah brief disetujui

1. Skema v9, seed COA, trigger, kolom tambahan, dan tes migrasi.
2. Mesin posting: penjualan, HPP, tempo, pelunasan piutang, pembelian, utang PBF.
3. Retur campuran, void, opname, pemusnahan, pemakaian internal, recall, pembatalan faktur.
4. Saldo awal dan jurnal manual bertemplate dengan otorisasi kedua.
5. Laporan Laba Rugi, Arus Kas, Neraca + drilldown + CSV + ambang materialitas.
6. Tutup buku dengan konfirmasi semua perangkat dan aturan sync periode.
7. RBAC, README, dokumen QA Fase 5.
8. CI hijau, serahkan ke QA Rilis. Tanpa merge, tag, atau rilis dari sisi developer.

## 16. Catatan revisi putaran 2

| Temuan QA | Penanganan di brief |
| :--- | :--- |
| 1. Retur campuran | Bagian 4.7: potong piutang dulu, refund sisanya; jurnal punya kredit Piutang dan Kredit Kas/Bank. |
| 2. Alokasi PPN, diskon, pembulatan; void setelah pelunasan/retur | Bagian 4.5 (rumus proporsional per item), 4.8 (void, pembatasan piutang, larangan void setelah retur), Bagian 7 (kebijakan PPN satu pilihan). |
| 3. Aturan pemakaian_internal, recall, batal faktur, penyesuaian_batal, draft; cutoff | Bagian 4.6 (tabel posting), 4.9 (aturan khusus), 4.10 (cutoff tanggal ekonomi vs kas). |
| 4. Subledger biaya vs PPN, toleransi, pecahan status, label Parsial | Bagian 4.2 (kolom PPN per satuan), 5.3 (diagnostik per status dan ambang), 7 (satu kebijakan PPN, toleransi 1 Rupiah), 8 (label Parsial tanpa beban; hapus pemicu COA yang tidak terukur). |
| 5. Nomor jurnal global, atomisitas, tutup buku semua perangkat, koreksi idempoten | Bagian 4.3 (UUID PK, jumlah_baris, tabel konfirmasi), 4.11 (nomor per perangkat), 6 (konfirmasi semua perangkat, konflik periode_tertutup), 11 (sync). |
| 6. Kriteria tambahan | Bagian 12: kriteria 5-11, 15-20, contoh retur campuran, contoh PKP, rumus shift tunai + modal awal, otorisasi kedua. |

## 17. Catatan revisi putaran 3 (kelengkapan dari Lead)

| Permintaan | Penanganan di brief |
| :--- | :--- |
| 1. PPN vs subledger eksplisit | Bagian 7: PKP memakai valuasi DPP tanpa PPN lewat kolom `ppn_satuan_dasar` dan `hpp_tanpa_ppn` di `batch_obat`/`pembelian_item`, tanpa mengubah `mutasi_stok`; selisih jurnal vs subledger maksimal 1 Rupiah. Retur membalik PPN proporsional per batch dengan `BigInt` largest remainder. |
| 2. Atomisitas jurnal | Bagian 4.3: `jumlah_baris` = jumlah baris nyata, dijaga trigger `AFTER INSERT` dan penghitungan ulang aplikasi sebelum commit; kepala tanpa baris penuh tidak mungkin tersimpan. |
| 3. Definisi laba_bersih_periode | Bagian 5.1 dan K5: laba bersih periode **sebelum beban pajak penghasilan**; PPN Keluaran adalah kewajiban, bukan beban; ambang default 2% dari nilai itu, bisa diubah owner. |
| 4. Siklus saldo_awal_akun | Bagian 4.3: draft boleh diedit; final menulis jurnal `saldo_awal`, membekukan baris, dan trigger menolak UPDATE/DELETE; koreksi hanya lewat jurnal koreksi. |
| 5. Contoh penyesuaian_batal | Bagian 12: contoh penghapusan murni (Cr Pendapatan Lain) dan batal karena retur (Cr Persediaan + PPN Masukan), plus aturan posting di tabel Bagian 4.6. |
