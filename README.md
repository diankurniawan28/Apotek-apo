# Apotek Pribadi

Aplikasi operasional apotek pribadi **offline-first** berbasis **Flutter** dan **SQLite** yang dirancang khusus untuk alur kerja apotek di Indonesia (Kemenkes / BPOM / CDOB / FI VI).

## Status & Riwayat Fase Pengembangan

| Fase / Rilis | Versi | Status | Ringkasan Cakupan |
| :--- | :--- | :--- | :--- |
| **Fase 0 — Fondasi Master & Mutasi** | `v0.1.0` | Selesai | Master Obat Farmasi RI (12 golongan, 5 jenis SP, satuan bertingkat `int`, kondisi suhu FI VI, soft-archive), batch FEFO + tie-breaker FIFO, buku mutasi `mutasi_stok` append-only, karantina & pemusnahan wajib BAP. |
| **Fase 1 — Kasir POS, Kepatuhan, & Cetak Struk** | `v0.2.0` | Selesai | Kasir POS FEFO, pemindai barcode EAN/GS1/2D BPOM, kepatuhan penjualan, retur pelanggan ke karantina, void atomik, dan cetak struk Bluetooth ESC/POS. |
| **Fase 2 — Pembelian PBF, Surat Pesanan, & Stok Opname** | `v0.3.0` | Selesai | Master Supplier PBF/CDOB/Narkotika, Surat Pesanan, penerimaan faktur PBF, Cold Chain multi-zona, reversal faktur, dan Stok Opname multi-mode. |
| **Hotfix Stabilitas** | `v0.3.1` | Selesai | Perbaikan stabilitas pasca-Fase 2. |
| **Gelombang Stabilisasi Audit** | `v0.3.2+5` | Selesai | Skema SQLite `v5`, temuan audit P0/P1/P2, hardening kasir/opname/pembelian, dan signing Android. Dirilis sebagai `v0.3.2` pada `main` commit `998c974`. |
| **Fase 3 — Sinkronisasi 2 Perangkat** | `v0.4.0+6` | Selesai | Sync idempoten dua perangkat, rekonsiliasi stok gabungan, pembatasan perangkat pendamping, server privat, dan layar pengaturan/rekonsiliasi. |
| **Hotfix & Audit Keandalan + Cetak Dokumen** | `v0.4.1+7` | Selesai | Perbaikan 8 temuan audit (F1-F4, B5-B8) & 4 carryover: snapshot sync kausal tanpa FK/konflik palsu, tahan batch negatif tanpa merusak batch sehat, hardening keamanan `sync_server/`, anti double-tap form/kasir, barcode GTIN-14/EAN-13 dua arah & QR BPOM, cetak dokumen PDF Android System Print (Nota 80 mm & A4 untuk printer Wi-Fi seperti HP DeskJet 2775), serta pembersihan izin Bluetooth Android 12+. |
| **Fase 4 — Resep, Racikan, Shift & RBAC, Utang PBF, Piutang, Register NPP** | `v0.5.0+8` | Selesai | Skema SQLite `v8`, resep & racikan non-steril dengan skrining 3 aspek, BUD otomatis dan etiket, shift kasir + berita acara selisih, RBAC 4 peran dengan PIN PBKDF2, utang PBF tempo append-only + aging, piutang pelanggan, Register NPP baca-saja + ekspor CSV dengan snapshot immutable, serta 10 item backlog audit Fase 4. |
| **Patch Register NPP — Rekonsiliasi Lokasi** | `v0.5.1+9` | Selesai | Register NPP menampilkan saldo aktif (layak guna), saldo karantina, dan total penguasaan secara terpisah; CSV memuat jenis mutasi, jumlah aktif/karantina, dan saldo aktif/karantina/total sehingga mutasi pemindahan ke karantina tidak lagi tampil sebagai efek net 0. |
| **Fase 5 — Akuntansi: Laba Rugi, Arus Kas, Neraca, Tutup Buku** | `v0.6.0+10` | Selesai | Skema SQLite `v9` + seed COA, mesin posting append-only bernomor `JU-YYYY-MM-<perangkat>-<urutan>` dengan kunci idempoten, HPP FIFO/FEFO per batch, saldo awal final & beku, jurnal manual bertemplate dengan otorisasi kedua APJ, laporan Laba Rugi/Arus Kas/Neraca + drilldown + CSV + label Parsial dengan ambang materialitas, tutup buku dengan konfirmasi semua perangkat, dan RBAC akuntansi (lihat matriks di bawah). |
| **Patch v0.6.2 — HPP PKP per batch** | `v0.6.2+12` | Selesai | Pembelian PKP menulis `hpp_tanpa_ppn` + `ppn_satuan_dasar` di batch (migrasi v10 memperbaiki batch lama dari detail pembelian), HPP penjualan/retur/pemusnahan PKP memakai DPP per unit, dan PPN Keluaran penjualan kasir mode PKP dipecah dari subtotal (11%, harga termasuk PPN) dengan pembalikan retur/void. |
| **Patch v0.6.3 — 6 Bug Audit** | `v0.6.3+13` | Selesai | Penjualan subtotal Rp0 ditolak awal dengan pesan jelas; nilai jual mutasi penjualan/void memakai alokasi sisa pembulatan di baris batch terakhir; konfirmasi tutup buku direset tiap putaran baru sehingga konfirmasi basi tidak memengaruhi pemeriksaan putaran berikutnya; bentrok nomor jurnal sync dicoba varian nomor atau gagal eksplisit (tidak hilang senyap); id saldo awal baru deterministik per akun dan finalisasi remote menghapus draft lokal akun sama agar saldo awal sama di kedua perangkat; PPN Keluaran kasir mode PKP dihitung dari DPP setelah diskon nota (contoh: subtotal 111.000, diskon 11.100, PPN 9.900) dan retur mengikuti pajak tersimpan. |
| **Patch v0.7.0 — Paket A: Buku Kas, Defecta, & Master Rak** | `v0.7.0+14` | Selesai | Skema SQLite `v11`: tabel `akun_kas` (pemetaan kas kecil/kas tokoh/QRIS/rekening ke satu akun COA) dan `rak` (master rak 1:1 dari teks lama), kolom `obat.rak_id` dan `surat_pesanan.kunci_idempoten`. Buku kas tanpa saldo tersimpan: saldo berjalan = `SUM(debit - kredit)` jurnal per akun yang dipetakan, dengan ekspor CSV. Defecta deterministik dari stok layak jual vs stok minimal (obat tanpa minimal dikecualikan), tombol "Jadikan SP" idempoten lewat kunci tanggal+supplier+isi item. Master rak menggantikan teks bebas dan tampil di daftar FEFO kasir. Audit sync: event beracun dicatat tiket `jurnal_beracun` tanpa menghentikan halaman, dan final saldo awal beku tidak pernah ditimpa finalisasi remote bernominal beda (tiket `konflik_saldo_awal_nominal`). || **Patch v0.7.0 — Paket A: Buku Kas, Defecta, & Master Rak** | `v0.7.0+14` | Selesai | Skema SQLite `v11`: tabel `akun_kas` (pemetaan kas kecil/kas tokoh/QRIS/rekening ke satu akun COA) dan `rak` (master rak 1:1 dari teks lama), kolom `obat.rak_id` dan `surat_pesanan.kunci_idempoten`. Buku kas tanpa saldo tersimpan: saldo berjalan = `SUM(debit - kredit)` jurnal per akun yang dipetakan, dengan ekspor CSV. Defecta deterministik dari stok layak jual vs stok minimal (obat tanpa minimal dikecualikan), tombol "Jadikan SP" idempoten lewat kunci tanggal+supplier+isi item. Master rak menggantikan teks bebas dan tampil di daftar FEFO kasir. Audit sync: event beracun dicatat tiket `jurnal_beracun` tanpa menghentikan halaman, dan final saldo awal beku tidak pernah ditimpa finalisasi remote bernominal beda (tiket `konflik_saldo_awal_nominal`). |
| **Patch v0.7.1 — Kas & Dokumen SP** | `v0.7.1+15` | Selesai | Skema SQLite `v12`: kolom `rak.is_lemari_terkunci` dan jejak apoteker (`nama_apoteker`, `nomor_sipa`) di `saldo_awal_akun`. Buku kas memakai `tanggal_kas` untuk pengelompokan/filter/saldo dengan fallback `tanggal` bertanda audit, kolom shift/petugas/nomor bukti di tiap baris, serta laporan serah terima per shift + CSV (kasir hanya shift sendiri). "Jadikan SP" memecah item defecta per golongan (narkotika satu obat per SP, nomor dari counter, idempoten per golongan, TTK/kasir ditolak untuk NPP, keluar draf wajib apoteker + SIPA). Saldo awal pasca-final hanya berubah lewat jurnal koreksi resmi; tiket konflik menawarkan aksi buat jurnal koreksi. Rak berpenanda lemari terkunci wajib untuk NPP, dengan peringatan di form/defecta/FEFO dan daftar "obat perlu dirapikan". |

## Arsitektur & Invarian Inti

1. Uang Rupiah dan kuantitas stok diproses sebagai bilangan bulat, tanpa floating point.
2. Saldo stok berasal dari buku mutasi append-only per batch dan ED, dengan alokasi FEFO.
3. Dokumen final dan mutasi dilindungi trigger immutable; draft tetap dapat diedit sesuai aturan domain.
4. Fitur sinkronisasi menjaga data lokal offline-first dan tidak menghapus atau menimpa mutasi.
5. Kewenangan farmasi ditegakkan berlapis: RBAC 4 peran di aplikasi, PIN PBKDF2-HMAC-SHA256 per pengguna, dan jejak audit append-only `audit_apotek`.
6. Pengujian memakai data dummy, tanpa data pasien atau transaksi asli.

## Cakupan Fitur (Fase 0 – Fase 5)

### Fase 0 (`v0.1.0+1`) — Master Obat, Batch FEFO, & Buku Mutasi Stok
- **Master Obat (Standar Farmasi RI):** pemisahan `bentuk_sediaan` dan `kekuatan`, pemisahan `golongan_obat` (12 golongan) dan `jenis_sp` (5 jenis SP), kunci otomatis `wajib_resep` dan `lemari_khusus_npp` untuk Narkotika/Psikotropika, kondisi suhu penyimpanan FI VI, satuan bertingkat dengan `faktor_ke_dasar` integer, serta soft-archive (`is_aktif`) tanpa hard-delete.
- **Invarian Uang & Stok:** seluruh nominal uang memakai integer Rupiah (`int`/`BigInt`, tanpa `double`/`float`); seluruh stok dan mutasi memakai integer satuan dasar.
- **Buku Mutasi Append-Only & FEFO:** saldo batch dihitung dari `SUM(efek_stok_*)` pada `mutasi_stok` (dilindungi trigger SQLite `BEFORE UPDATE` dan `BEFORE DELETE`), alokasi FEFO memblokir `tanggal_ed <= hari_ini`, tie-breaker FIFO (`tanggal_masuk`, `nomor_batch`, `id`), serta alur karantina, retur karantina, dan pemusnahan wajib No. BAP.

### Fase 1 (`v0.2.0+2`) — Kasir, Scan Barcode, & Printer Thermal Bluetooth
- **Kasir & Checkout Kepatuhan:** scan barcode/QR (EAN-13, GS1, NIE BPOM), alokasi FEFO otomatis, diskon item & diskon nota, pembulatan tunai opsional, validasi resep/OWA/LASA/rantai dingin, serta penyimpanan transaksi atomik.
- **Void & Retur Pelanggan:** pembatalan nota (void) dan retur pelanggan masuk karantina dengan buku mutasi append-only.
- **Struk & Printer Bluetooth ESC/POS:** pemformatan struk dengan profil apotek dan cetak thermal Bluetooth dengan timeout aman; kegagalan cetak tidak membatalkan transaksi yang sudah tersimpan.

### Fase 2 (`v0.3.0+3`) & Hotfix (`v0.3.1+4`) — Pembelian PBF, Stok Opname, & Alokasi Retur
- **Pembelian PBF & Surat Pesanan:** manajemen Supplier PBF, Surat Pesanan (Reguler, Prekursor, OOT, Psikotropika, Narkotika) dengan pemisahan SP Terkendali dan pembatasan kuota + item SP, penerimaan faktur PBF (parsial/penuh, bonus, PPN masukan, perhitungan HPP dengan `BigInt` anti-overflow `int64`), penolakan keras (*hard-block* Opsi A) saat deviasi Cold Chain / CCP (suhu luar rentang, coolbox/icepack bermasalah, atau VVM C/D), dan reversal/pembatalan faktur sync-safe.
- **Stok Opname & Karantina:** sesi opname penuh/parsial/cek karantina, penolakan batch non-aktif & ED pada finalisasi, kewajiban investigasi + APJ/SIPA untuk selisih obat terkendali, serta status pajak Non-PKP UMKM (`mode_pkp = 0`).
- **Hotfix `v0.3.1+4`:** alokasi diskon nota & pembulatan tunai berbasis *largest-remainder* deterministik (`BigInt` tanpa float) dan *cap dua lapis* (per item & per transaksi) pada retur penjualan.

### Fase 3 (`v0.4.0+6`) — Sinkronisasi 2 Perangkat Android
- **Migrasi SQLite `v1/v2/v3/v4/v5 → v6`:** penghapusan ketergantungan `rowid` lokal melalui `urutan_baris` (6 tabel anak), stempel kausal HLC (`hlc_timestamp`) dan jejak `source_device_id`, tabel `sync_state`, `sync_outbox`, `sync_applied_events`, `sync_id_alias`, `sync_konflik`, serta `sync_audit_log` append-only.
- **Penomoran Lintas Perangkat & Resolusi Natural Key:** semua nomor dokumen menyertakan `device_code` (`TRX-<CODE>-...`, `RTR-<CODE>-...`, `PB-<CODE>-...`, `SP-*-<CODE>-...`, `SO-<CODE>-...`, `REC-<CODE>-...`, `OBT-<CODE>-...`, `SUP-<CODE>-...`) dengan kompatibilitas baca nomor lama; resolusi natural key `batch_obat`, `satuan_obat`/barcode, SKU/kode supplier kembar (`-SYNC-<CODE>`), dan faktur PBF ganda (`-KONFLIK-<CODE>`).
- **Protokol Sync Idempoten & Kepatuhan Farmasi RI:**
  - Enqueue atomik ke `sync_outbox` (dokumen `draft` dan konfigurasi printer Bluetooth tetap lokal per perangkat).
  - `mutasi_stok` append-only (`INSERT OR IGNORE` by `id`) dan idempoten via `sync_applied_events`.
  - Deteksi otomatis saldo gabungan negatif (oversell offline serentak) → tahan batch dari FEFO/keluar baru + buka tiket `sync_konflik` (`kritis_terkendali` untuk NPP/OOT/Prekursor) + Berita Acara Rekonsiliasi Sync (`selisih_administratif_sync` vs `kehilangan_fisik_terkonfirmasi`, banner PerBPOM 12/2025 Pasal 10 & Permenkes 5/2023 Pasal 86–88).
  - Kontrol perangkat `pendamping` (`batasi_terkendali_utama = 1` default) untuk penjualan offline NPP/OOT/Prekursor, SP Terkendali, dan finalisasi SO, dengan buka-kunci APJ tercatat di `sync_audit_log`.
  - Resolusi konflik Master Obat & Status Batch **monotonik konservatif** (status lebih ketat menang; `dimusnahkan` hanya sah jika ada mutasi `pemusnahan` + No. BAP resmi).
- **Server Sync Privat (`sync_server/`):** Python 3.12 stdlib murni + SQLite WAL (`server.py`, `storage.py`, `backup.py` dengan `sqlite3.Connection.backup()` & `--verify-restore`, template `sync_server/deploy/` non-aktif untuk `systemd` & `tailscale serve`). Klien Flutter (`lib/services/sync_client.dart`) memakai `dart:io` `HttpClient` dan mewajibkan `https://` selain loopback pengujian.

### Hotfix & Audit (`v0.4.1+7`) - Stabilisasi Sync, Keamanan, Barcode, & Cetak Dokumen
- **Perbaikan Sync & Mutasi Stok (F1-F4):**
  - **F1:** `enqueueInitialSnapshot()` mengirim master `batch_obat` dan mutasi standalone (`saldo_awal`, karantina, retur PBF, pemusnahan) sebelum transaksi/pembelian/SO sehingga upgrade DB `v5 -> v6` tanpa outbox lama tersinkron tanpa gagal FK.
  - **F2:** Penulisan `mutasi_stok` tidak lagi gagal oleh `CHECK (saldo_akhir_obat >= 0)` saat satu batch sedang negatif/ditahan; batch negatif/ditahan dikecualikan dari draft Stok Opname dengan banner peringatan agar batch lain yang sehat tetap bisa beroperasi normal.
  - **F3:** Urutan snapshot kausal (inflow sebelum transaksi/outflow, status akhir `dimusnahkan_lot` di tahap akhir, evaluasi saldo negatif ditunda sampai akhir siklus pull) mencegah tiket konflik palsu; `event_id` diberi scope `device_id`; tombol Inisialisasi dinonaktifkan saat belum paired atau pada perangkat Pendamping.
  - **F4:** Penanganan aman bentrok kode dokumen `UNIQUE` (`nomor_nota`, `nomor_retur`, `nomor_sp`, `nomor_penerimaan`, `nomor_ba` final/batal, `nomor_rekonsiliasi`) termasuk siklus reversal auto-SP dan pakai ulang `nomor_sp`, tanpa memutus FK `mutasi_stok` atau tabel anak.
- **Anti Double-Tap, Keamanan Server & Kontrol APJ, Barcode (B5-B7):**
  - **B5:** Guard re-entrancy dan blokir tombol Back (`PopScope`) saat simpan aktif pada Kasir, Checkout, Stok Masuk, Form Obat, Pembelian, Surat Pesanan, Stok Opname, dialog Retur/Mutasi Batch, dan Sinkronisasi.
  - **B6:** Hardening `sync_server/` (bootstrap secret via header `X-Bootstrap-Secret` tanpa merotasi token aktif, autentikasi sebelum baca body + `Connection: close` untuk HTTP 413, `daemon_threads` & `socket_timeout`, rate-limit pairing per IP & kode, enkripsi backup OpenSSL lewat variabel lingkungan `APOTEK_OPENSSL_PASS` dengan temp file `0600`/`0700` dan atomic rename). Penguncian Pendamping diperluas ke semua 6 endpoint obat terkendali; rekonsiliasi stok dibatasi di Perangkat Utama dengan koreksi karantina (`qtyKarantinaAktual`); pemblokiran event `obat_upserted` usang (stale) dan sinkronisasi reaktivasi supplier serta penghapusan barcode.
  - **B7:** Pencocokan barcode dua arah GTIN-14 berawalan `0` <-> EAN-13 (baik saat scan maupun pencarian katalog) dan pengisian otomatis `nie_bpom` saat scan QR BPOM di Form Obat tanpa menimpa barcode satuan.
- **Dua Jalur Cetak Dokumen & Struk (B8):**
  - **Cetak Struk Bluetooth (ESC/POS):** untuk printer thermal Bluetooth yang sudah paired (memerlukan alamat MAC dan izin Android 12+ `BLUETOOTH_CONNECT` saja, tanpa `BLUETOOTH_SCAN`).
  - **Cetak Dokumen Android System Print / PDF:** mendukung **Nota 80 mm** (tinggi halaman dinamis & lebar kolom 80 mm tetap proporsional di kertas A4) dan **A4** pada `TransaksiSuksesScreen`, `TransaksiDetailScreen`, `RiwayatScreen`, `SuratPesananDetailScreen` (A4), dan `StokOpnameDetailScreen` (A4). Dirancang agar kompatibel langsung dengan printer Wi-Fi/inkjet seperti **HP DeskJet 2775** tanpa pairing Bluetooth atau alamat MAC. Status cetak menampilkan `"Dialog cetak dibuka..."` secara akurat, dan kegagalan cetak tidak membatalkan transaksi yang sudah tersimpan.
- **Carryover Stabilisasi (#1-#4):**
  - **#1:** `PRAGMA busy_timeout = 5000` + retry hingga 3x khusus bentrok `UNIQUE transaksi.nomor_nota` saat koneksi SQLite paralel.
  - **#2:** Pembersihan izin `BLUETOOTH_SCAN` dari manifest/native Android + dialog panduan izin **Perangkat Terdekat (Bluetooth)** dengan tombol **Buka Setelan Aplikasi** (`ACTION_APPLICATION_DETAILS_SETTINGS`).
  - **#3:** Penanda eksplisit **"Konflik Void vs Retur, menunggu rekonsiliasi APJ"** di Riwayat & Detail Transaksi, serta pencegahan pengurangan ganda omzet harian pada nota batal yang bentrok dengan retur offline.
  - **#4:** Penggabungan panggilan paralel `SyncRepository.syncNow()` dan reset state bersih bila sinkronisasi gagal.

### Fase 4 (`v0.5.0+8`) - Resep & Racikan, Shift Kasir & RBAC, Utang PBF, Piutang, & Register NPP
- **Skema SQLite `v8` (Register NPP):** migrasi `v7 -> v8` menambahkan 7 kolom snapshot immutable pada `mutasi_stok` (`nama_obat_snapshot`, `bentuk_sediaan_snapshot`, `kekuatan_snapshot`, `golongan_obat_snapshot`, `jenis_sp_snapshot`, `nomor_resep_snapshot`, `pasien_snapshot`), mengisi backfill dari master dan dokumen lama, membuat indeks `idx_mutasi_stok_npp_golongan`, serta menjalankan ulang langkah kompatibilitas `status_bayar = 'retur_sebagian'` (4e/4f) untuk basis data kandidat v7. Jaring `onOpen` idempoten memperbaiki basis data yang `user_version` sudah 8 tanpa kolom/CHECK tersebut.
- **Register NPP (Pasal 86 ayat (2) Permenkes 5/2023):** layar baca-saja menurunkan tiap baris dari buku mutasi, bukan tabel register terpisah. Filter golongan (narkotika, psikotropika, prekursor, atau semua) dan periode; saldo awal/akhir menampilkan aktif (layak guna), karantina, dan total penguasaan secara terpisah. Ekspor CSV RFC 4180 (BOM UTF-8) memuat jenis mutasi, jumlah aktif/karantina per mutasi, saldo aktif/karantina/total, nama obat, bentuk sediaan, kekuatan, golongan, nomor batch, ED, arah mutasi, tanggal, nomor dokumen/resep, tujuan penyerahan, identitas pasien, dan petugas. Pemindahan ke karantina tidak hilang sebagai efek net 0: kuantitas dan dokumennya tetap tercatat, sedangkan total penguasaan tidak berubah.
- **Akses Register NPP:** hanya `APJ` dan `Apoteker Pendamping` (aksi RBAC `registerNpp` + verifikasi PIN 6 digit). Kasir/TTK ditolak. Snapshot identitas obat bersifat permanen: perubahan master atau perubahan nama obat setelah transaksi tidak mengubah baris register lama, dan baris tersinkron lintas perangkat secara idempoten tanpa duplikasi.
- **Master obat terkendali:** narkotika, psikotropika, dan prekursor wajib mengisi `bentuk_sediaan` dan `kekuatan` agar snapshot register lengkap; batch tetap menyimpan `tanggal_ed`.
- **Skema SQLite `v7` (12 tabel baru):** `pengguna`, `shift_kasir`, `resep`, `resep_item`, `racikan`, `racikan_bahan`, `resep_komunikasi`, `salinan_resep`, `pembelian_pembayaran`, `piutang`, `piutang_pembayaran`, dan `audit_apotek`. Tabel `transaksi` mendapat kolom `shift_id`, `petugas_id`, dan `resep_id`; `mutasi_stok` serta `sync_konflik` dibangun ulang dengan trigger append-only/immutable yang setara; `pengaturan_apotek` mendapat `auto_cut_thermal`.
- **Resep & Racikan:**
  - Nomor resep `RSP-<CODE>-...` lintas perangkat, pencatatan identitas pasien/dokter, item resep, tuslah/embalase, salinan resep dan iter (wajib APJ), serta komunikasi dokter.
  - Skrining 3 aspek (administratif, farmasetik, klinis) dengan kewajiban catatan saat status Tidak Sesuai, lalu status `terskrin`, `ditangguhkan`, atau `dibatalkan`.
  - Peracikan non-steril (puyer, kapsul, salep, krim, sirup, tetes, sediaan lain) memakai alokasi FEFO per bahan dan menulis `mutasi_stok` `pemakaian_racikan`. Sediaan steril ditolak karena apotek tidak memiliki fasilitas aseptik.
  - BUD otomatis mengambil batas terpendek antara tabel praktik USP 795 (bukan pasal regulasi), batas produksi awal PerBPOM 5/2026 butir 2.59-2.60, dan ED terpendek bahan. Etiket mencetak warna putih/biru, flag kocok dahulu, cara simpan, dan tanggal BUD.
- **Shift Kasir & Berita Acara:**
  - Satu shift `buka` per perangkat, nomor `SFT-<CODE>-...`, modal awal, apoteker jaga opsional, verifikasi PIN kasir, dan ringkasan tunai/non-tunai/retur/void/pelunasan piutang.
  - Tutup shift menghitung ekspektasi kas, mewajibkan catatan saat selisih kas tidak nol, dan mewajibkan otorisasi APJ saat shift memuat transaksi obat terkendali.
  - Berita acara tutup shift dapat dicetak melalui jalur dokumen PDF/thermal yang sama dengan dokumen lain.
- **RBAC & Pengguna:**
  - 4 peran (`APJ`, `Apoteker Pendamping`, `TTK/TVF`, `Kasir`) dengan matriks aksi sesuai UU 17/2023 dan Permenkes 5/2026, termasuk pembatasan kasir hanya menutup shift miliknya dan akses Register NPP khusus APJ/Apoteker Pendamping.
  - PIN 6 digit disimpan sebagai PBKDF2-HMAC-SHA256 dengan salt acak dan jumlah iterasi per pengguna; PIN polos tidak pernah disimpan atau disinkronkan. Salah PIN 5 kali mengunci akun selama 5 menit.
  - Delegasi tertulis penerimaan NPP untuk Apoteker Pendamping, validasi SIPA aktif, dan jejak audit `audit_apotek` untuk pembuatan/perubahan pengguna, shift, resep, serta otorisasi.
- **Utang PBF & Piutang:**
  - Pembayaran utang PBF dicatat append-only di `pembelian_pembayaran` (cicilan, potongan retur dengan nomor BA, penyesuaian), tanpa mengubah nominal faktur. Sisa utang dihitung dengan `BigInt` dan dikelompokkan aging: belum jatuh tempo, 0-30, 31-60, 61-90, dan >90 hari.
  - Piutang pelanggan dibuat hanya dari transaksi `selesai`, mewajibkan nama, nomor HP, alamat, dan jatuh tempo yang tidak mendahului tanggal nota. Pembayaran parsial append-only, kelebihan bayar ditolak, dan status menjadi `lunas` saat sisa nol.
- **Backlog Audit Fase 4 (10 item):** guard anti double-tap dan `PopScope` pada form/dialog baru, koneksi Bluetooth dengan timeout terpisah dan penulisan bertahap per chunk, `proguard-rules.pro` untuk build rilis, normalisasi satuan `mcgL`/`mcgm`, pengaturan auto-cut thermal, penghormatan header `Retry-After` dinamis pada sync client, serta rotasi backup harian dan verifikasi immutability di `sync_server/`.

## Fase 5 (`v0.6.0+10`) — Akuntansi: Jurnal, Laporan Keuangan, & Tutup Buku
- **Mesin posting:** setiap kejadian bisnis (penjualan tunai/tempo, HPP FIFO per batch dengan FEFO, pelunasan piutang, pembelian, utang PBF, retur campuran, void, opname, pemusnahan, pemakaian internal, recall, pembatalan faktur) menulis jurnal append-only dengan `total_debit = total_kredit` dan `jumlah_baris` yang dijaga trigger; nomor jurnal `JU-YYYY-MM-<kode_perangkat>-<urutan 3-digit>` dan kunci idempoten mencegah duplikat saat retry/sync.
- **Saldo awal:** APJ mengisi nominal per akun (akun `3-2000` dikecualikan sebagai penyeimbang otomatis), pratinjau debit/kredit, final hanya bila seimbang dan semua `no_bukti` terisi; setelah final baris beku dan `tanggal_mulai_pembukuan` diturunkan dari `MIN(tanggal_bukti)`.
- **Jurnal manual bertemplate:** Beban, Modal, Prive, Aset Tetap, Koreksi. Status `menunggu_otorisasi` tidak mengubah saldo; disetujui APJ kedua yang berbeda dari pembuat; penolakan wajib alasan dan tercatat di `keterangan`.
- **Laporan:** Laba Rugi, Arus Kas (tunai/non-tunai), dan Neraca dengan drilldown per akun dan ekspor CSV (memuat kolom sumber & nomor dokumen). Semua nominal integer Rupiah. Label **Parsial** muncul bila ada HPP belum tersedia atau selisih subledger di atas `ambang_materialitas_persen` (default 2% laba bersih sebelum pajak, bisa diubah owner ke 1%/2%/5%/isian sendiri di Pengaturan > Akuntansi & Pelaporan).
- **Tutup buku:** APJ meminta tutup (`menunggu_konfirmasi`), setiap perangkat aktif mengirim konfirmasi `setuju`/`tolak` dengan cek outbox kosong; semua setuju baru bisa ditutup. Satu tolak membatalkan permintaan. Jurnal baru pada periode `ditutup` ditolak; koreksi memakai `jurnal_asal_id` dan periode terbuka.
- **RBAC akuntansi (matriks):**

| Peran | Laporan | Saldo Awal | Jurnal Manual | Tutup Buku |
| :--- | :--- | :--- | :--- | :--- |
| APJ | lihat + ekspor | isi + final | buat + setujui | minta tutup + konfirmasi |
| Apoteker Pendamping | lihat + ekspor | lihat | tidak | konfirmasi tutup |
| TTK | tidak | tidak | tidak | tidak |
| Kasir | tidak | tidak | tidak | tidak |

## Patch v0.7.0 (`v0.7.0+14`) — Paket A: Buku Kas, Defecta, & Master Rak
- **Skema SQLite `v11`:** tabel `akun_kas` (id, `akun_id` FK, kode, nama, jenis `kas_kecil`/`kas_tokoh`/`qris`/`rekening_bank`, aktif, default unik) dan `rak` (id, kode, nama, zona suhu, aktif), kolom `obat.rak_id`, `surat_pesanan.kunci_idempoten` (unique partial), tipe konflik baru `konflik_saldo_awal_nominal` dan `jurnal_beracun`, seed `KAS-01` (akun `1-1000`) dan `BNK-01` (akun `1-1100`), serta backfill rak 1:1 dari `obat.lokasi_rak` (jumlah rak = jumlah lokasi unik).
- **Buku kas:** saldo tidak pernah disimpan di tabel sendiri; `BukuKasRepository` menghitung saldo awal, saldo berjalan per baris, dan saldo akhir dari `jurnal_baris` (debit - kredit) pada akun COA yang dipetakan. Rentang tanggal wajib valid, hasil dipakai langsung untuk CSV RFC 4180 (BOM UTF-8). RBAC: APJ + Apoteker Pendamping boleh baca, kasir/TTK ditolak.
- **Defecta:** daftar belanja otomatis dari selisih stok layak jual terhadap `stok_minimal` (obat tanpa minimal tidak masuk; batch ED lewat tidak dihitung layak), diurutkan nama obat, deterministik untuk data dan hari sama. "Jadikan SP" membuat SP draft dengan kunci idempoten `defecta:<tanggal>:<supplier>:<sha256(item)>`, jadi ditekan dua kali tidak menduplikasi; campuran jenis SP ditolak.
- **Master rak:** layar pengelolaan rak (APJ) menggantikan teks bebas; menyimpan rak mengikat `obat.rak_id` dan tetap menulis `lokasi_rak` untuk kompatibilitas. Form obat memilih rak dari dropdown master, daftar FEFO kasir menampilkan lokasi rak, dan opname parsial per rak membaca master rak aktif.
- **Perbaikan audit sync:** event pull yang gagal diterapkan (misal jurnal bentrok CHECK) dicatat sebagai tiket `jurnal_beracun` dengan sebab sebenarnya, ditandai `sync_applied_events.status = gagal`, dan cursor `last_pulled_seq` tetap maju sehingga sync tidak macet permanen. Finalisasi saldo awal remote dengan nominal berbeda tidak menimpa final beku lokal; selisih dicatat sebagai tiket `konflik_saldo_awal_nominal` dan hanya boleh diratakan lewat jurnal koreksi.
- **RBAC baru:** `kelolaAkunKas` dan `kelolaRak` hanya APJ; `bacaBukuKas` APJ + Apoteker Pendamping. Semua tabel baru ikut outbox sync idempoten (`akun_kas_upserted`, `rak_upserted`).

## Patch v0.7.1 (`v0.7.1+15`) — Kas & Dokumen SP
- **Skema SQLite `v12`:** `rak.is_lemari_terkunci` (default 0) dan `saldo_awal_akun.nama_apoteker` + `nomor_sipa`; index `jurnal(tanggal_kas)` dan `jurnal(tipe_sumber, sumber_id)` mempercepat laporan kas. Migrasi idempoten lewat `applyV12Schema`.
- **Buku kas berbasis tanggal kas:** baris, filter rentang, saldo awal, dan urutan memakai `COALESCE(tanggal_kas, tanggal)`. `tanggal` jurnal hanya kolom audit "Tanggal Jurnal". Baris warisan tanpa `tanggal_kas` memakai `tanggal` dan ditandai "tanggal jurnal (data lama)" di layar dan CSV. Koreksi bulan lalu dengan `tanggal_kas` bulan ini muncul di bulan kas dan saldo akhir tetap cocok dengan SUM jurnal akun.
- **Serah terima shift:** tiap baris buku kas membawa `shift_id`, nama petugas, dan nomor bukti dari transaksi sumber (join `tipe_sumber` + `sumber_id`), tanpa tabel saldo baru. Tab "Serah Terima Shift" menampilkan saldo awal, total masuk/keluar, saldo akhir, kas fisik, selisih, dan penutup; ekspor CSV tersedia. Dua shift sehari berjumlah sama dengan total buku kas harian. RBAC `bacaSerahTerimaShift`: APJ dan Apoteker Pendamping melihat semua shift, kasir hanya shift miliknya, TTK ditolak.
- **"Jadikan SP" per golongan:** satu tekan menghasilkan draf SP terpisah untuk reguler/prekursor/OOT/psikotropika/narkotika. Narkotika tetap satu obat per SP. Nomor memakai counter `generateNextNomorSp` per jenis/tahun, kunci idempoten per (tanggal, supplier, jenis, isi) sehingga tekan ulang tidak menggandakan. SP tetap draf sampai dikirim; nama apoteker dan nomor SIPA wajib terisi sebelum keluar draf. TTK dan kasir tidak boleh menerbitkan SP NPP.
- **Saldo awal dan koreksi:** finalisasi mencatat nama apoteker, SIPA, dan waktu. Setelah final, perubahan hanya lewat jurnal koreksi seimbang (alasan, nilai lama, nilai baru, petugas); baris final tidak pernah diubah dan Neraca bergerak sesuai jurnal. Tiket konflik saldo awal antar perangkat menawarkan aksi "Buat Jurnal Koreksi Saldo Awal".
- **Rak lemari terkunci:** master rak memiliki penanda lemari terkunci. Obat narkotika/psikotropika di rak biasa atau tanpa rak memunculkan peringatan di form obat, defecta, dan layar FEFO, serta masuk daftar "obat perlu dirapikan" di Master Rak sampai dipindahkan.

## Struktur Direktori
- `lib/domain/`: enum farmasi/kasir/pembelian/opname/sync/fase4, model data (termasuk `pengguna`, `shift_kasir`, `resep`, `keuangan`, `mutasi_stok`), aturan validasi, HLC clock, kalkulator FEFO, pembayaran, retur (`BigInt`), pembelian (`BigInt`), RBAC, BUD racikan, aging utang/piutang, builder CSV Register NPP, dan hasher PIN, serta pemformat struk ESC/POS dan layout PDF etiket/dokumen.
- `lib/data/`: skema SQLite `v1–v12` + trigger append-only/immutable (`schema.dart`, `app_database.dart`), repository domain (`obat`, `stok`, `transaksi`, `pengaturan`, `supplier`, `pembelian`, `stok_opname`, `sync`, `pengguna`, `shift`, `resep`, `keuangan`, `register_npp`, `akuntansi`, `laporan`, `tutup_buku`, `akun_kas`, `buku_kas`, `defecta`, `rak`), penulis mutasi stok dengan snapshot NPP (`mutasi_stok_writer.dart`), helper sync DB/Fase 4, dan seeder data dummy.
- `lib/services/`: layanan scanner barcode, printer thermal Bluetooth, layanan cetak dokumen PDF Android System Print (`document_printer_service.dart`, `receipt_pdf_layout.dart`), ekspor CSV Register NPP via Android `ACTION_CREATE_DOCUMENT` (`register_npp_export_service.dart`), dan `HttpSyncClient` (`dart:io`).
- `docs/`: panduan pengujian fisik perangkat & printer (`docs/qa-fisik-v041.md`, `docs/qa-fisik-v050.md`, `docs/qa-fisik-v060.md`).
- `lib/ui/`: tema aplikasi, widget kepatuhan farmasi, shell 8 tab (`Kasir`, `Resep`, `Stok`, `Pembelian`, `Keuangan`, `Shift`, `Riwayat`, `Pengaturan`), hub Resep/Racikan, hub Shift & Pengguna (Shift, Pengguna, Jejak Otorisasi), hub Keuangan (Utang PBF, Piutang Pelanggan, Saldo Awal, Jurnal Manual, Laporan, Tutup Buku, Akun Kas, Buku Kas), layar Defecta & Master Rak, layar Register NPP baca-saja (`register_npp_screen.dart`), layar `SyncScreen`, `SyncReconciliationScreen`, serta banner peringatan konflik sync.
- `sync_server/`: server REST/JSON Python 3.12 stdlib murni (`server.py`, `storage.py`, `backup.py`), template deployment (`deploy/`), dan suite uji (`tests/test_sync_server.py`, `tests/test_backup.py`).
- `test/`: unit test domain (`test/domain/`), integration test SQLite & sync 2 perangkat (`test/data/`), serta widget test (`test/ui/`).

## CI/CD, Pengujian, & Penandatanganan Rilis Android
Workflow `.github/workflows/ci.yml` berjalan otomatis pada `push`, `pull_request` ke `main`, dan tag `v*`:
1. **Job `analyze_and_test`:**
   - `flutter pub get`
   - `flutter analyze --fatal-infos --fatal-warnings`
   - `flutter test` (seluruh unit, integrasi SQLite, migrasi `v1–v12`, sync 2 perangkat, RBAC/shift/resep/keuangan/Register NPP Fase 4, defecta/rak/buku kas v0.7.0–v0.7.1, dan widget test)
   - `python3 -m unittest discover -s sync_server/tests -v` (pengujian server sync, pairing, push/pull idempoten, revoke, dan backup + verify-restore)
2. **Job `build_android_apk`:**
   - Membangun APK rilis Android (`flutter build apk --release`) dan memverifikasi tanda tangan APK.
   - **Release signing** memerlukan 4 GitHub Secrets berikut di *Settings → Secrets and variables → Actions*:
     1. `ANDROID_KEYSTORE_BASE64`
     2. `ANDROID_KEYSTORE_PASSWORD`
     3. `ANDROID_KEY_ALIAS`
     4. `ANDROID_KEY_PASSWORD`
   - Pada branch/PR tanpa 4 secrets, CI memakai fallback debug signing (`SIGNING_STATUS=DEBUG_FALLBACK_NO_RELEASE_KEYSTORE`); saat 4 secrets terpasang penuh, CI menandatangani dengan keystore permanen (`SIGNING_STATUS=RELEASE_SIGNED`).
   - Pada **tag `v*`**, ke-4 secrets wajib terisi penuh (*fail fast* jika kosong).

## Aturan Operasional & Batas Verifikasi
- **Build & Tes Flutter:** selalu dijalankan melalui GitHub Actions (tidak membangun Flutter/Android SDK secara lokal di VPS).
- **Kerahasiaan Data & Keystore:** gunakan hanya data dummy untuk pengujian; keystore rilis hanya disimpan di GitHub Secrets dan cadangan aman pemilik.
- **Deployment Server Sync:** berkas di `sync_server/deploy/` merupakan template non-aktif untuk disiapkan administrator infrastruktur di belakang Tailscale (`tailscale serve` HTTPS tailnet-only + backup harian).
- **Batas Verifikasi Otomatis:** CI memverifikasi analisis statis, unit/integration/widget test Flutter (SQLite FFI), unittest server Python, dan integritas tanda tangan APK. Pengujian fisik pada perangkat Android nyata (kamera barcode, Bluetooth thermal printer, cetak langsung ke HP DeskJet 2775 lewat Android System Print, jaringan Tailscale antar-HP, alur resep/racikan, buka-tutup shift, serta pencatatan utang/piutang) belum dijalankan oleh CI dan harus diverifikasi memakai daftar uji di [docs/qa-fisik-v050.md](docs/qa-fisik-v050.md).
