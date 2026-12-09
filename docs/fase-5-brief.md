# Brief Fase 5: Laporan Laba Rugi, Arus Kas, dan Neraca

Status: **draf untuk ditinjau Lead dan QA**. Belum ada implementasi luas.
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

## 2. Keputusan yang menunggu owner

| No | Pertanyaan | Default aman di brief | Alasan |
| :-- | :--- | :--- | :--- |
| K1 | Kebijakan HPP: biaya batch FEFO atau rata-rata tertimbang per obat? | **Biaya batch FEFO**. Setiap penjualan sudah mencatat batch yang keluar di `transaksi_item_batch`, jadi HPP bisa ditelusuri per baris tanpa state tambahan. | Rata-rata tertimbang butuh tabel saldo HPP berjalan dan rawan berbeda saat sync dua perangkat. Bila owner memilih rata-rata, tambah akun "Selisih Valuasi Persediaan" agar jurnal tetap seimbang. |
| K2 | Tanggal mulai pembukuan: hari ini, atau memposting ulang transaksi lama? | **Hari owner menyelesaikan saldo pembuka**. Transaksi sebelum tanggal itu ditandai "pra-pembukuan" dan tidak masuk laporan. | Posting ulang massal berisiko salah klasifikasi dan sulit diuji. Bisa dibuat alat terpisah setelah MVP. |
| K3 | Periode tutup buku: bulanan atau tahunan? | **Bulanan**, boleh dikosongkan (tanpa tutup) selama owner belum butuh. | Bulanan cocok dengan pemeriksaan kas shift dan laporan PPN masa. |
| K4 | Aset tetap dan penyusutan | **Hanya pencatatan perolehan aset tetap, tanpa penyusutan otomatis**. | Penyusutan butuh kebijakan umur ekonomis dan metode. Ditunda agar tidak mengarang angka. |

Bila owner tidak menjawab, brief ini dipakai dengan default di atas.

## 3. Peta data yang diverifikasi

| Kebutuhan | Sumber yang ada | Catatan |
| :--- | :--- | :--- |
| Penjualan | `transaksi`, `transaksi_item`, `transaksi_item_batch` | `subtotal`, `diskon_nota`, `pajak_nominal`, `tuslah_embalase`, `pembulatan_nominal`, `total_bayar`, `metode_bayar`, `status_transaksi`, `status_bayar`, `dibatalkan_pada`. |
| HPP penjualan | `transaksi_item_batch.qty_dasar` + biaya batch | Biaya batch ada di `batch_obat.harga_beli_satuan_dasar` dan `pembelian_item.hpp_satuan_dasar`. Batch tanpa biaya (0) ditandai, bukan dianggap gratis. |
| Pembelian | `pembelian`, `pembelian_item`, `pembelian_pembayaran` | `total_faktur`, `total_ppn_masukan`, `metode_pembayaran`, `status_pembayaran`, `jenis_entri` (`pembayaran`, `potongan_retur`, `penyesuaian_batal`). |
| Utang PBF | `pembelian` + `pembelian_pembayaran` | Sisa = `total_faktur` - pembayaran - potongan retur (pola `KeuanganRepository`). |
| Piutang | `piutang`, `piutang_pembayaran` | Sisa tersimpan di `piutang.sisa_piutang`; pembayaran append-only. |
| Retur pelanggan | `retur_penjualan`, `retur_penjualan_item` | Nilai retur dan `metode_refund`; barang masuk karantina lewat `mutasi_stok`. |
| Void | `transaksi.status_transaksi = 'dibatalkan'`, `dibatalkan_pada` | Tidak ada hapus. |
| Stok opname | `stok_opname`, `stok_opname_item` | `nilai_selisih`, `hpp_satuan_dasar`, mutasi masuk/keluar. |
| Kas shift | `shift_kasir` | `modal_awal`, `total_tunai`, `total_non_tunai`, `total_retur`, `total_void`, `total_pelunasan_piutang`, `kas_fisik`, `selisih_kas`. Modal shift adalah kas laci, bukan modal pemilik. |
| Beban non-kasir | **tidak ada** | Belum ada tabel beban, gaji, sewa, listrik, prive, atau setoran modal. Ini celah utama untuk Laba Rugi dan Arus Kas. |
| Bagan akun / jurnal | **tidak ada** | Perlu tabel baru skema v9. |

Kesimpulan peta data: penjualan, pembelian, piutang, utang, retur, void, dan stok sudah cukup untuk membentuk jurnal. Beban di luar transaksi apotek belum punya sumber, jadi harus ada input manual kecil.

## 4. Model akuntansi

### 4.1 Prinsip

1. **Double-entry**: setiap jurnal punya minimal dua baris, total debit = total kredit, nominal integer Rupiah.
2. **Append-only**: jurnal dan baris tidak boleh diubah atau dihapus. Koreksi dibuat sebagai jurnal pembalik yang merujuk jurnal asal.
3. **Idempoten**: setiap jurnal punya kunci sumber unik, misalnya `penjualan:<id>:pendapatan` dan `penjualan:<id>:hpp`. Sync ulang tidak menggandakan jurnal.
4. **Satu arah posting**: dokumen final langsung menulis jurnal di transaksi database yang sama. Tidak ada laporan yang membaca tabel dokumen secara langsung.
5. **Periode tertutup tidak ditulis ulang**: jurnal dengan tanggal di periode tertutup ditolak. Koreksi masuk ke periode terbuka pertama dengan `jurnal_asal_id` dan alasan.

### 4.2 Skema v9 (5 tabel baru)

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
| `id` | TEXT | PK, UUID |
| `nomor_jurnal` | TEXT | UNIQUE, mis. `JU-2026-000001` |
| `tanggal` | TEXT | `YYYY-MM-DD`, tanggal ekonomi |
| `waktu_posting` | TEXT | ISO lokal |
| `tipe_sumber` | TEXT | CHECK: `penjualan`, `hpp_penjualan`, `pembelian`, `pembayaran_utang`, `potongan_retur_pbf`, `piutang`, `pelunasan_piutang`, `retur_penjualan`, `hpp_retur`, `void_penjualan`, `void_hpp`, `opname`, `pemusnahan`, `beban`, `modal`, `prive`, `aset_tetap`, `saldo_awal`, `koreksi` |
| `sumber_id` | TEXT | id dokumen sumber, boleh NULL untuk jurnal manual |
| `kunci_idempoten` | TEXT | UNIQUE, format `<tipe_sumber>:<sumber_id>:<peran>` |
| `jurnal_asal_id` | TEXT | FK `jurnal(id)`, wajib untuk `koreksi` dan pembalik |
| `keterangan` | TEXT | teks bebas |
| `no_bukti` | TEXT | nomor bukti untuk jurnal manual |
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

**`periode_akuntansi`**

| Kolom | Tipe | Aturan |
| :--- | :--- | :--- |
| `id` | TEXT | PK |
| `kode` | TEXT | UNIQUE, `YYYY-MM` |
| `tanggal_awal`, `tanggal_akhir` | TEXT | `YYYY-MM-DD` |
| `status` | TEXT | CHECK: `terbuka`, `ditutup` |
| `ditutup_pada`, `ditutup_oleh` | TEXT | diisi saat tutup |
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

Trigger append-only: `jurnal`, `jurnal_baris`, `saldo_awal_akun` yang sudah `final` menolak UPDATE dan DELETE. `saldo_awal_akun` status `draft` masih boleh diedit sebelum dibekukan.

### 4.3 Bagan akun awal (seed, `is_sistem = 1`)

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
| 7-1000 | Pendapatan Lain | pendapatan_lain | kredit |
| 7-1100 | Selisih Lebih Stok Opname | pendapatan_lain | kredit |
| 8-1000 | Beban Lain | beban_lain | debit |
| 8-1100 | Selisih Kurang Stok Opname | beban_lain | debit |
| 8-1200 | Beban Susut dan Pemusnahan | beban_lain | debit |
| 8-1300 | Beban Pajak dan Administrasi | beban_lain | debit |

Owner boleh menambah sub-akun di bawah `6-xxxx` dan `8-xxxx`. Akun `is_sistem` tidak boleh dihapus atau diubah tipenya.

### 4.4 Aturan posting per dokumen

| Dokumen | Debit | Kredit | Kunci idempoten |
| :--- | :--- | :--- | :--- |
| Penjualan lunas | Kas atau Bank sebesar `total_bayar`; Diskon Penjualan sebesar `diskon_nota`; Pembulatan (bila negatif) | Penjualan sebesar `subtotal`; Tuslah sebesar `tuslah_embalase`; PPN Keluaran sebesar `pajak_nominal`; Pembulatan (bila positif) | `penjualan:<id>:pendapatan` |
| HPP penjualan | HPP Penjualan | Persediaan Obat | `penjualan:<id>:hpp` |
| Penjualan tempo | Piutang Usaha sebesar `total_bayar`; Diskon dan Pembulatan seperti di atas | Penjualan, Tuslah, PPN Keluaran | `penjualan:<id>:pendapatan` |
| Pelunasan piutang | Kas atau Bank | Piutang Usaha | `piutang_pembayaran:<id>` |
| Pembelian tunai | Persediaan sebesar DPP bersih; PPN Masukan bila PKP | Kas atau Bank | `pembelian:<id>:perolehan` |
| Pembelian tempo | Persediaan sebesar DPP bersih; PPN Masukan bila PKP | Utang PBF | `pembelian:<id>:perolehan` |
| Pembayaran utang PBF | Utang PBF | Kas atau Bank | `pembelian_pembayaran:<id>` |
| Potongan retur PBF | Utang PBF | Persediaan sebesar biaya batch yang diretur | `potongan_retur:<id>` |
| Retur pelanggan | Retur Penjualan sebesar `total_nilai_retur`; Persediaan sebesar HPP barang kembali | Kas, Bank, atau Piutang sesuai `metode_refund`; HPP Penjualan sebesar HPP barang kembali | `retur:<id>:nilai`, `retur:<id>:hpp` |
| Void transaksi | Kebalikan penuh jurnal penjualan dan HPP | Kebalikan penuh | `void:<id>:pendapatan`, `void:<id>:hpp` |
| Opname lebih | Persediaan | Selisih Lebih Stok Opname | `opname:<id>:<item_id>` |
| Opname kurang | Selisih Kurang Stok Opname | Persediaan | `opname:<id>:<item_id>` |
| Pemusnahan | Beban Susut dan Pemusnahan | Persediaan sebesar biaya batch | `pemusnahan:<mutasi_id>` |
| Beban manual | Akun beban pilihan | Kas atau Bank | `beban:<id>` |
| Setoran modal | Kas atau Bank | Modal Pemilik | `modal:<id>` |
| Prive | Prive | Kas atau Bank | `prive:<id>` |
| Beli aset tetap | Aset Tetap | Kas, Bank, atau Utang Lain | `aset:<id>` |
| Saldo awal | Sesuai saldo normal tiap akun | Saldo Awal / Laba Ditahan sebagai penyeimbang | `saldo_awal:<akun_id>` |

Catatan:

- `subtotal` sudah memuat diskon per item. Diskon nota dipisah agar terlihat di laporan.
- PPN hanya dibukukan bila `pengaturan_apotek.mode_pkp = 1`. Bila tidak PKP, PPN Masukan masuk ke biaya perolehan persediaan.
- `pembulatan_nominal` bisa positif atau negatif. Bila positif, kredit akun Pembulatan. Bila negatif, debit akun Pembulatan.
- Retur pelanggan yang masuk karantina tetap dihitung sebagai persediaan (nilai ada, lokasi karantina). Pemusnahan berikutnya yang memindahkan nilai ke beban.
- `shift_kasir.modal_awal` tidak dijurnal sebagai modal pemilik. Itu kas laci untuk kembalian, bukan setoran modal.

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
- **Retur**: mengurangi pendapatan pada tanggal retur, bukan tanggal nota asal. Barang kembali menambah persediaan dan membalik HPP.
- **Void**: membalik penjualan dan HPP pada tanggal void. Nota asal tetap ada.
- **PPN**: tidak masuk pendapatan. PPN Keluaran adalah kewajiban.
- **Laba bersih** tidak dipindah ke laba ditahan lewat jurnal penutup. Neraca menghitung laba berjalan sebagai akumulasi `4-xxxx`, `5-xxxx`, `6-xxxx`, `7-xxxx`, `8-xxxx` sejak tanggal mulai.

Label: "Parsial" bila saldo awal belum final, ada batch tanpa biaya, atau ada periode tanpa tutup yang sudah lewat 45 hari (pengingat, bukan penghalang).

### 5.2 Arus Kas (basis kas, per periode)

Sumber: semua baris jurnal yang menyentuh akun `1-1000` (Kas) dan `1-1100` (Bank dan QRIS), dipisah per akun.

Klasifikasi:

| Kategori | Isi |
| :--- | :--- |
| Operasi | Penerimaan penjualan tunai dan non-tunai, pelunasan piutang, pembayaran utang PBF, pembayaran beban, refund retur, PPN dibayar |
| Investasi | Pembelian aset tetap |
| Pendanaan | Setoran modal, prive |

Baris laporan: saldo awal kas dan bank, arus masuk per kategori, arus keluar per kategori, arus kas bersih, saldo akhir. Kolom terpisah: Tunai, Non-tunai, Total.

- Penerimaan penjualan memakai `total_bayar` yang benar-benar masuk kas atau bank. Untuk tempo, tidak ada arus kas sampai pelunasan.
- Retur dengan `metode_refund` tunai mengurangi kas; refund ke piutang tidak mengurangi kas.
- Modal awal shift tidak dihitung sebagai arus kas masuk. Ia perpindahan kas internal.
- Rekonsiliasi opsional: total arus kas tunai periode dibandingkan jumlah `shift_kasir.total_tunai - total_retur - total_void + total_pelunasan_piutang`. Selisih ditampilkan sebagai peringatan, bukan koreksi otomatis.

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
- Total kewajiban.

Ekuitas:

- Modal Pemilik = `3-1000`.
- Prive = `3-1100` (pengurang).
- Saldo Awal / Laba Ditahan = `3-2000`.
- Laba berjalan = penjumlahan akun pendapatan, kontra pendapatan, HPP, beban, pendapatan lain, dan beban lain sejak tanggal mulai sampai tanggal laporan.
- Total ekuitas.

Pemeriksaan: Total aset = Total kewajiban + Total ekuitas. Bila selisih bukan 0, tampilkan "Selisih neraca" dan blokir ekspor sampai dijelaskan. Selisih berarti ada jurnal tidak seimbang atau data rusak, bukan pembulatan.

Pemeriksaan silang (diagnostik, tidak mengubah angka):

- Nilai persediaan jurnal dibandingkan Σ(qty batch saldo × biaya batch). Selisih ditampilkan.
- Saldo piutang jurnal dibandingkan `SUM(piutang.sisa_piutang)`.
- Saldo utang jurnal dibandingkan sisa utang PBF dari `pembelian` + `pembelian_pembayaran`.
- Bila salah satu selisih ada, neraca diberi label "Perlu rekonsiliasi subledger" dan daftar dokumen yang perlu dicek.

Label "Parsial sejak <tanggal>": wajib bila saldo awal belum final, COA belum lengkap, atau ada aset tanpa penyusutan. Tidak ada klaim "neraca lengkap".

## 6. Periode, tanggal, dan koreksi

- Tanggal laporan memakai tanggal lokal perangkat seperti yang sudah tersimpan di kolom teks ISO. Tidak ada konversi zona waktu.
- Periode inklusif: `tanggal_awal` 00:00 sampai `tanggal_akhir` 23:59:59.999. Perbandingan memakai 10 karakter pertama tanggal.
- `periode_akuntansi` dibuat otomatis saat jurnal pertama di bulan itu, atau saat owner membuka periode.
- Tutup buku hanya untuk peran APJ. Syarat: semua jurnal seimbang, tidak ada saldo awal `draft`, tidak ada shift `buka`, dan semua perangkat sudah sync tanpa antrean outbox.
- Jurnal dengan tanggal di periode `ditutup` ditolak. Koreksi setelah tutup memakai tanggal periode terbuka pertama, `jurnal_asal_id`, dan alasan wajib.
- Jurnal telat dari perangkat lain yang tanggalnya jatuh di periode tertutup tidak diposting diam-diam. Baris masuk `sync_konflik` dengan jenis `periode_tertutup`, APJ memilih periode tujuan koreksi.
- Laporan periode tertutup boleh dibuka ulang sebagai tampilan baca-saja, tanpa menulis ulang jurnal.

## 7. HPP dan valuasi persediaan

Default brief (K1): **biaya perolehan batch yang keluar sesuai FEFO**.

- HPP satu baris penjualan = Σ(`transaksi_item_batch.qty_dasar` × biaya satuan dasar batch).
- Biaya batch diambil dari `batch_obat.harga_beli_satuan_dasar`, yang diisi dari `pembelian_item.hpp_satuan_dasar` saat penerimaan.
- Batch tanpa biaya (0) dihitung 0 dan dihitung sebagai baris "HPP belum tersedia". Laporan menampilkan jumlah baris dan qty yang terpengaruh, tidak menyembunyikannya.
- Valuasi persediaan = Σ(qty saldo batch × biaya batch), dipisah layak jual dan karantina. Batch kedaluwarsa tetap dinilai sampai dimusnahkan, tetapi ditandai "ED lewat".
- Retur pelanggan yang masuk karantina menambah persediaan sebesar biaya batch asal. Pemusnahan mengeluarkan nilai itu ke beban.
- Tidak memakai `obat.harga_beli_referensi` sebagai HPP. Kolom itu hanya referensi input.

Bila owner memilih rata-rata tertimbang (K1), perubahan desain: tambah tabel saldo HPP berjalan per obat, HPP keluar memakai rata-rata saat itu, valuasi batch tetap biaya perolehan, dan selisihnya dibukukan ke akun "Selisih Valuasi Persediaan". Brief ini tidak mengimplementasikan jalur itu sebelum ada keputusan.

## 8. Saldo awal dan label parsial

- Owner mengisi saldo awal per akun dengan tanggal bukti dan nomor bukti (rekening koran, berita acara stok, daftar aset).
- Total debit dan kredit saldo awal harus seimbang. Bila belum, status tetap `draft` dan tombol final terkunci.
- Saat final, aplikasi membuat jurnal `saldo_awal` bertanggal `tanggal_bukti`, membekukan baris saldo awal, dan menetapkan `tanggal_mulai_pembukuan`.
- Setelah beku, koreksi saldo awal hanya lewat jurnal koreksi di periode terbuka, bukan edit baris.
- Data sebelum `tanggal_mulai_pembukuan` ditandai "pra-pembukuan" di daftar dokumen dan tidak masuk laporan.
- Tanpa saldo awal final, ketiga laporan tetap bisa dibuka dengan label "Parsial (saldo awal belum ada)" dan hanya menampilkan mutasi sejak data pertama yang dijurnal.

## 9. Layar dan alur

```text
Keuangan
  Laporan
    Laba Rugi        periode, baris, drilldown, ekspor CSV
    Arus Kas         periode, tunai/non-tunai/total, rekonsiliasi shift, ekspor CSV
    Neraca           tanggal, aset/kewajiban/ekuitas, cek seimbang, ekspor CSV
  Pembukuan
    Saldo Awal       isi per akun, pratinjau seimbang, final & beku (APJ)
    Jurnal Manual    template beban, modal, prive, aset tetap, koreksi
    Daftar Jurnal    filter tanggal/tipe, detail baris, tautan dokumen
    Tutup Buku       daftar periode, tutup (APJ), status
```

Detail layar:

- **Laba Rugi**: pemilih periode (bulan ini, bulan lalu, rentang pilih), badge status (Final/Parsial), tiap baris bisa dibuka menjadi daftar jurnal dan dokumen sumber. Ekspor CSV memuat baris laporan, nilai, akun, tanggal, nomor dokumen, dan sumber.
- **Arus Kas**: pemilih periode, tab Tunai/Non-tunai/Total, kartu saldo awal dan akhir, tabel arus per kategori, peringatan rekonsiliasi shift bila selisih.
- **Neraca**: pemilih tanggal (default hari ini), tiga kolom, badge "Seimbang" atau "Selisih", panel diagnostik subledger, ekspor CSV.
- **Saldo Awal**: daftar akun dengan kolom nominal, tanggal bukti, nomor bukti; total debit/kredit berjalan; tombol Final hanya aktif bila seimbang dan semua bukti terisi.
- **Jurnal Manual**: form bertemplate, bukan jurnal umum bebas. Owner memilih template, akun lawan, nominal, tanggal, nomor bukti, keterangan. Pratinjau baris debit/kredit sebelum simpan.
- **Tutup Buku**: daftar periode dan status, tombol tutup dengan daftar syarat yang harus hijau.

Semua layar punya keadaan kosong (belum ada jurnal), memuat, dan galat. Tanpa data, tampilkan penjelasan singkat dan tautan ke Saldo Awal.

## 10. RBAC

| Peran | Laporan | Saldo Awal | Jurnal Manual | Tutup Buku |
| :--- | :--- | :--- | :--- | :--- |
| apj | lihat + ekspor | isi + final | buat + koreksi | tutup |
| apoteker_pendamping | lihat + ekspor | lihat | tidak | tidak |
| ttk | tidak | tidak | tidak | tidak |
| kasir | tidak | tidak | tidak | tidak |

Default ini mengikuti pola Register NPP (hanya APJ dan Apoteker Pendamping). Bila owner ingin kasir melihat ringkasan kas harian, itu fitur terpisah.

## 11. Migrasi dan sinkronisasi

Migrasi v8 ke v9:

1. `onCreate`: buat 5 tabel baru, indeks, trigger, seed COA dengan `INSERT OR IGNORE` per `kode`.
2. `onUpgrade(8, 9)`: buat tabel, indeks, trigger, seed COA. Tidak ada backfill jurnal.
3. `onOpen`: jaring idempoten seperti v8, memastikan tabel dan seed COA ada walau `user_version` sudah 9.
4. Tidak mengubah tabel lama. Tidak menyentuh `mutasi_stok`, `transaksi`, atau `piutang`.
5. Tes migrasi: DB v8 berisi data penjualan dan stok dibuka di v9 tanpa kehilangan data, COA lengkap, jurnal kosong, buka ulang idempoten.

Sinkronisasi:

- Tabel baru ikut sync dengan payload append-only: `akun`, `jurnal`, `jurnal_baris`, `saldo_awal_akun`, `periode_akuntansi`.
- `kunci_idempoten` unik mencegah jurnal ganda saat event yang sama diterapkan dua kali.
- Konflik `akun` diselesaikan per `kode`: akun sistem menang; akun tambahan owner digabung, kode sama dengan nama berbeda dicatat sebagai konflik.
- `periode_akuntansi` bersifat monoton: `terbuka` ke `ditutup` menang. Penutupan hanya boleh saat antrean outbox kosong.
- Jurnal yang masuk untuk periode tertutup ditahan di `sync_konflik`, tidak diposting.

## 12. Kriteria terima

1. Setiap jurnal yang ditulis punya total debit = total kredit; tes menyapu seluruh jurnal dan gagal bila ada yang tidak seimbang.
2. Menjalankan ulang posting dokumen yang sama tidak menambah jurnal (kunci idempoten).
3. Contoh sintetis di bawah menghasilkan Laba Rugi, Arus Kas, dan Neraca persis seperti tabel.
4. Penjualan tempo menambah pendapatan dan piutang, tidak menambah kas. Pelunasan menambah kas dan mengurangi piutang.
5. Retur mengurangi pendapatan pada tanggal retur, menambah persediaan sebesar HPP batch, dan mengurangi kas hanya bila refund tunai.
6. Void membalik penjualan dan HPP penuh, tanpa menghapus nota asal.
7. Penulisan ke periode tertutup ditolak; koreksi masuk periode terbuka dengan rujukan jurnal asal.
8. Neraca seimbang pada contoh sintetis; selisih subledger ditampilkan sebagai diagnostik.
9. Saldo awal tidak bisa final bila debit ≠ kredit; setelah final, baris tidak bisa diedit.
10. Migrasi v8 ke v9 membuka DB lama tanpa error dan tanpa backfill jurnal.
11. Sync dua perangkat menghasilkan satu jurnal per dokumen dan satu saldo akhir.
12. RBAC: kasir dan TTK tidak bisa membuka laporan; Apoteker Pendamping tidak bisa menutup buku.
13. CSV tiap laporan memuat kolom sumber dan nomor dokumen.
14. Semua nominal integer Rupiah; tidak ada `double` di jalur laporan.

Contoh sintetis untuk tes (non-PKP, tanpa pajak):

| Kejadian | Dampak |
| :--- | :--- |
| Saldo awal: Kas 5.000.000, Persediaan 3.000.000, Modal 8.000.000 | Neraca seimbang |
| Beli 10 box @ 50.000 tunai | Kas -500.000, Persediaan +500.000 |
| Jual 2 box @ 75.000 tunai | Kas +150.000, Pendapatan +150.000, HPP 100.000, Persediaan -100.000 |
| Jual 1 box @ 75.000 tempo | Piutang +75.000, Pendapatan +75.000, HPP 50.000, Persediaan -50.000 |
| Retur 1 box dari penjualan tunai, refund tunai | Kas -75.000, Pendapatan -75.000, Persediaan +50.000, HPP -50.000 |

Hasil yang diharapkan: pendapatan neto 150.000, HPP 100.000, laba 50.000, kas 4.575.000, persediaan 3.400.000, piutang 75.000, total aset 8.050.000, ekuitas 8.050.000.

## 13. Risiko dan batas verifikasi

- **Data historis tidak lengkap**: transaksi sebelum tanggal mulai tidak dibukukan. Laporan awal hanya mencerminkan periode sejak saldo awal, dan harus berlabel parsial.
- **HPP batch 0**: batch lama tanpa biaya membuat HPP terlalu rendah. Ditandai dan dihitung jumlah barisnya, tidak diklaim akurat.
- **Beban non-kasir**: hanya seakurat yang diinput owner. Tidak ada impor rekening bank di MVP.
- **Aset tetap**: tanpa penyusutan, nilai aset tetap bisa lebih tinggi dari nilai buku sebenarnya.
- **Tutup buku multi-perangkat**: butuh disiplin sync. Jurnal telat ditahan sebagai konflik, bukan diposting diam-diam.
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

## 15. Urutan implementasi setelah brief disetujui

1. Skema v9, seed COA, trigger, dan tes migrasi.
2. Mesin posting: penjualan, HPP, tempo, pelunasan piutang, pembelian, utang PBF.
3. Retur, void, opname, pemusnahan.
4. Saldo awal dan jurnal manual bertemplate.
5. Laporan Laba Rugi, Arus Kas, Neraca + drilldown + CSV.
6. Tutup buku dan aturan sync periode.
7. RBAC, README, `docs/qa-fisik-v051.md` atau dokumen QA Fase 5.
8. CI hijau, serahkan ke QA Rilis. Tanpa merge, tag, atau rilis dari sisi developer.
