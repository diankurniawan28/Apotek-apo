# Panduan QA Fisik Rilis v0.4.1+7

Dokumen ini menjadi daftar uji fisik yang wajib dijalankan pada perangkat Android nyata dan printer target setelah seluruh job CI GitHub Actions hijau. Pengujian otomatis di CI tidak mencakup perangkat keras kamera, Bluetooth, dialog cetak Android PrintManager, printer fisik Wi-Fi, maupun jaringan Tailscale antar-HP.

## Prasyarat Uji
- 2 perangkat Android nyata (HP Utama dan HP Pendamping), salah satunya menggunakan Android 12 atau lebih baru untuk verifikasi izin Bluetooth.
- APK rilis `v0.4.1+7` bertanda tangan rilis (`SIGNING_STATUS=RELEASE_SIGNED`).
- Printer Wi-Fi target: **HP DeskJet 2775** (terhubung ke Wi-Fi yang sama dengan HP, dengan HP Print Service Plugin / Mopria / Default Print Service aktif).
- Printer thermal Bluetooth 58 mm atau 80 mm (opsional untuk menguji jalur Bluetooth ESC/POS dan izin Android 12+).
- Gunakan **hanya data dummy** (bukan data pasien, resep, atau transaksi asli).

---

## 1. Cetak Dokumen PDF via Android System Print (HP DeskJet 2775)
Pastikan pengaturan printer Bluetooth **dikosongkan** (tanpa alamat MAC) agar terkonfirmasi bahwa mode dokumen independen dari Bluetooth.

- [ ] **Nota 80 mm dari Layar Transaksi Sukses:**
  1. Lakukan penjualan dummy (minimal 2 item, 1 item diberi diskon, metode Tunai).
  2. Pilih chip **Nota 80 mm**, ketuk **Cetak Dokumen Nota 80 mm**.
  3. Pastikan dialog Android Print terbuka dan status di layar menampilkan **"Dialog cetak dibuka. Pilih printer dan konfirmasi cetak."** (bukan klaim sudah tercetak).
  4. Pilih **HP DeskJet 2775** (kertas A4), cetak.
  5. Verifikasi hasil fisik: lebar kolom nota tetap rapi proporsional ~80 mm (tidak melar penuh A4), seluruh teks Rupiah utuh (tidak terpotong margin atas/bawah/kiri/kanan), total bayar dan kembalian akurat.
- [ ] **Nota A4 dari Layar Transaksi Sukses & Detail Transaksi:**
  1. Pilih chip **A4**, ketuk **Cetak Dokumen A4**.
  2. Pilih **HP DeskJet 2775** (kertas A4), cetak.
  3. Verifikasi hasil fisik: header profil apotek, rincian item, diskon, baris `Diterima | Kembalian`, dan footer terbaca jelas tanpa terpotong margin bawah printer HP DeskJet 2775.
- [ ] **Cetak Ulang dari Tab Riwayat Transaksi:**
  1. Pada daftar Riwayat dengan minimal 2 nota, uji **Cetak Dokumen Nota 80 mm** dan **Cetak Dokumen A4** pada salah satu nota.
  2. Batalkan dialog cetak atau matikan koneksi printer sebelum konfirmasi, pastikan tidak crash dan banner status/error hanya muncul pada kartu transaksi terkait (tidak terduplikasi ke kartu nota lain).
  3. Ketuk **Coba lagi** pada banner error cetak dokumen, pastikan dialog cetak dokumen terbuka kembali (tidak salah mengalihkan ke cetak Bluetooth).
- [ ] **Printer Mati di Tengah Proses / Koneksi Putus:**
  1. Matikan **HP DeskJet 2775** saat dialog cetak dipilih atau saat cetak dikirim.
  2. Pastikan transaksi yang sudah tersimpan di SQLite **tidak dibatalkan/hilang** dan aplikasi tetap responsif saat kembali ke layar kasir/riwayat.
- [ ] **Cetak Dokumen A4 Surat Pesanan (SP) & Berita Acara Stok Opname (BA SO):**
  1. Buka SP berstatus **Dikirim** (termasuk 1 SP Narkotika dummy), ketuk **Cetak Dokumen A4** -> pastikan memuat `unit dasar` dan angka terbilang untuk SP Narkotika serta blok tanda tangan APJ.
  2. Buka BA Stok Opname berstatus **Final**, ketuk **Cetak Dokumen A4** -> pastikan tanggal ED terformat `DD/MM/YYYY`, baris cek karantina memakai label karantina, dan halaman panjang terpaginasi rapi.

---

## 2. Izin Bluetooth Android 12+ & Jalur Thermal ESC/POS
- [ ] **Verifikasi Manifest & Dialog Izin Android 12+:**
  1. Pada HP Android 12+, buka **Pengaturan Android > Aplikasi > Apotek Pribadi > Izin**.
  2. Pastikan aplikasi hanya meminta izin **Perangkat Terdekat (Bluetooth)** (`BLUETOOTH_CONNECT`) saat tombol **Cari Printer Paired** atau **Tes Cetak** ditekan, tanpa meminta izin lokasi.
- [ ] **Penolakan Izin Bluetooth & Tombol Buka Setelan Aplikasi:**
  1. Tolak izin **Perangkat Terdekat** saat diminta.
  2. Pastikan muncul dialog berjudul **"Izin Perangkat Terdekat (Bluetooth)"** lengkap dengan tombol **"Buka Setelan Aplikasi"**.
  3. Ketuk **"Buka Setelan Aplikasi"** -> pastikan layar *App Info / Setelan Aplikasi* milik Apotek Pribadi langsung terbuka.
  4. Aktifkan izin lalu kembali ke aplikasi -> **Cari Printer Paired** dan **Tes Cetak** bekerja normal (jika printer thermal tersedia).

---

## 3. Sinkronisasi 2 HP dari Database Upgrade (v0.4.0 -> v0.4.1)
- [ ] **Upgrade & Inisialisasi Snapshot Awal:**
  1. Pada HP Utama yang sudah memiliki data dummy (master obat, saldo awal, pembelian, penjualan, karantina, pemusnahan dengan BAP, dan SO final), install APK `v0.4.1+7` di atas versi sebelumnya.
  2. Pastikan data lama utuh dan versi skema tetap `v6`.
  3. Hubungkan ke `sync_server` privat (setelah `sync_server/` versi v0.4.1 dideploy oleh admin), jalankan **Unggah Data Awal ke Server (Inisialisasi)** lalu **Sinkronkan Sekarang** di HP Utama.
  4. Pair HP Pendamping (fresh install) dan jalankan **Sinkronkan Sekarang**.
  5. Verifikasi di HP Pendamping: tidak ada error FK, **0 tiket konflik palsu** di layar Rekonsiliasi, seluruh stok aktif, stok karantina, dan batch `dimusnahkan` identik dengan HP Utama.
  6. Pastikan pada HP Pendamping tombol **Unggah Data Awal ke Server (Inisialisasi)** dalam keadaan nonaktif.
- [ ] **Kunci Obat Terkendali di HP Pendamping:**
  1. Dalam kondisi terkunci default, coba lakukan stok masuk / pemusnahan / posting pembelian untuk obat OOT/NPP dummy di HP Pendamping -> harus ditolak dengan pesan jelas.
  2. Coba lakukan buka-kunci APJ di HP Pendamping -> sinkronkan -> pastikan catatan audit `buka_kunci_terkendali_pendamping` muncul di Audit Log HP Utama.
- [ ] **Konflik Void vs Retur Offline:**
  1. Buat 1 transaksi dummy dan sinkronkan ke kedua HP.
  2. Matikan internet di kedua HP; lakukan **Void** di HP Utama dan **Retur** di HP Pendamping pada nota yang sama.
  3. Nyalakan internet dan sinkronkan kedua HP -> pastikan di tab **Riwayat** dan **Detail Transaksi** tampil label **"Konflik Void vs Retur, menunggu rekonsiliasi APJ"** dan **Omzet Bersih** harian tidak berkurang dua kali.

---

## 4. Uji Stress Anti Double-Tap & Scan Barcode
- [ ] **Double-Tap Kasir & Form Simpan:**
  1. Ketuk cepat tombol **Checkout** 2-3 kali beruntun di Kasir -> layar Checkout hanya terbuka 1 kali.
  2. Ketuk cepat tombol **Bayar & Simpan** 2-3 kali beruntun -> hanya tercipta 1 nota di Riwayat dan stok hanya terpotong 1 kali; tombol Back tidak keluar saat proses simpan berjalan.
  3. Di **Form Faktur PBF** dan **Form Surat Pesanan**, ketuk **Simpan Draft** lalu ketuk **Back** -> daftar Pembelian / SP langsung memuat draft baru tanpa perlu muat ulang manual.
- [ ] **Scan Barcode GTIN-14 / EAN-13 & QR BPOM:**
  1. Pada **Form Obat**, pindai kode **QR BPOM** (`(90)...`) -> pastikan kolom **NIE BPOM** terisi otomatis disertai notifikasi *"NIE BPOM diisi dari QR."* dan kolom barcode satuan tetap kosong.
  2. Simpan obat dengan barcode GTIN-14 berawalan `0` (14 digit), lalu pindai barcode EAN-13 (13 digit tanpa `0` depan) di Kasir dan Pencarian Obat -> obat dan satuan harus ditemukan otomatis (dan berlaku sebaliknya).

---

## Catatan Penyelesaian QA Fisik
- Tanggal uji: `____-__-__`
- Penguji: `____________________`
- Model HP Utama & versi Android: `____________________`
- Model HP Pendamping & versi Android: `____________________`
- Printer fisik yang diuji: `HP DeskJet 2775 / Thermal (opsional)`
- Hasil akhir: `[ ] LULUS` / `[ ] PERLU PERBAIKAN` (lampirkan catatan temuan bila ada).
