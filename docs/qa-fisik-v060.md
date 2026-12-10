# Panduan QA Fisik Rilis v0.6.0+10 (Fase 5 Akuntansi)

Dokumen ini adalah daftar uji fisik yang wajib dijalankan pada perangkat Android nyata setelah seluruh job CI GitHub Actions hijau. CI sudah menguji migrasi SQLite `v1–v9`, unit/integration test repository (saldo awal, jurnal manual, laporan Laba Rugi/Arus Kas/Neraca, tutup buku), widget test, dan seluruh logika domain Fase 5, tetapi belum menguji alur dua perangkat nyata, printer fisik, maupun perilaku aplikasi di Android sungguhan.

## Prasyarat Uji
- 2 perangkat Android nyata (HP Utama dan HP Pendamping), minimal satu perangkat Android 12+.
- APK rilis `v0.6.0+10` bertanda tangan rilis (`SIGNING_STATUS=RELEASE_SIGNED`).
- `sync_server/` versi `v0.6.0` sudah dideploy admin di belakang Tailscale.
- Printer thermal Bluetooth 58/80 mm bila jalur cetak laporan akan diuji.
- Gunakan **hanya data dummy**. Jangan memakai data transaksi asli.

---

## 1. Upgrade Database `v8 -> v9`
- [ ] **Upgrade di HP Utama:**
  1. Install APK `v0.6.0+10` di atas database dummy `v0.5.1+9` skema `v8`.
  2. Buka aplikasi dan pastikan tidak ada crash saat upgrade.
  3. Cek di Pengaturan/Diagnostik bahwa versi skema menjadi `9`.
  4. Verifikasi data lama utuh: master obat, batch, saldo stok, transaksi, pembelian, resep, shift, utang, dan piutang.
  5. Pastikan COA seed v9 terisi: akun `1-1000` (Kas), `3-1000` (Modal), `4-1000` (Pendapatan), `5-1000` (HPP), dan `6-1000` (Beban Gaji) tersedia.
- [ ] **Migrasi Ulang Aman (Idempoten):**
  1. Tutup lalu buka ulang aplikasi 2 kali.
  2. Pastikan tidak ada error `no such table` atau `no such column`, dan jumlah baris `jurnal` tidak bertambah otomatis.

---

## 2. Saldo Awal (APJ)
- [ ] **Buka tab Keuangan > Saldo Awal** dengan peran APJ.
  1. Isi nominal Kas `1-1000` 10.000.000 dengan tanggal bukti dan nomor bukti; Modal `3-1000` 10.000.000.
  2. Pastikan pratinjau debit = kredit sebelum final.
  3. Coba final saat belum seimbang: pastikan ditolak dengan pesan yang jelas.
  4. Finalkan: pastikan status menjadi final/beku, `tanggal_mulai_pembukuan` terisi, dan baris tidak bisa diedit lagi.
- [ ] **RBAC:** login sebagai Apoteker Pendamping: layar saldo awal hanya baca; tombol isi/final nonaktif atau ditolak.

---

## 3. Jurnal Manual & Otorisasi Kedua
- [ ] **Buat draf (APJ 1):** template Beban, akun debit `6-1000`, kredit `1-1000`, nominal 500.000. Pastikan pratinjau debit/kredit tampil sebelum simpan dan status `menunggu_otorisasi`.
- [ ] **Persetujuan (APJ 2):**
  1. Login sebagai APJ berbeda: setujui draf. Pastikan jurnal terposting dengan nomor `JU-2026-12-<perangkat>-001` dan saldo akun berubah.
  2. Coba setujui jurnal buatan sendiri: pastikan ditolak.
  3. Tolak satu draf dengan alasan: pastikan alasan tersimpan pada `keterangan` dan draf bisa diperbaiki lalu diajukan ulang.
- [ ] **RBAC:** kasir dan TTK tidak bisa membuka tab Laporan maupun Jurnal Manual; Apoteker Pendamping tidak bisa membuat jurnal manual.

---

## 4. Laporan Laba Rugi, Arus Kas, Neraca
- [ ] **Laba Rugi:** buka laporan periode berjalan. Pastikan pendapatan, HPP, beban, dan laba bersih sesuai skenario dummy (integer Rupiah, tanpa desimal).
- [ ] **Arus Kas:** bandingkan tunai vs non-tunai; pastikan penjualan tempo tidak menambah kas, pelunasan menambah kas.
- [ ] **Neraca:** pastikan total aset = total kewajiban + ekuitas pada skenario dummy, dan laba berjalan muncul di ekuitas.
- [ ] **Drilldown & CSV:** buka rincian akun dan ekspor CSV; pastikan CSV memuat kolom sumber dan nomor dokumen.
- [ ] **Label Parsial:** buat skenario batch tanpa biaya (HPP 0) di atas ambang; pastikan label Parsial "HPP tidak lengkap" tampil.

---

## 5. Ambang Materialitas
- [ ] Buka **Pengaturan > Akuntansi & Pelaporan**. Pastikan dropdown ambang 1%/2%/5%/isian sendiri, default 2%.
- [ ] Ubah ke 5% dan simpan; buka ulang Pengaturan dan pastikan nilai tersimpan; label laporan memakai ambang baru.
- [ ] Isian sendiri di luar 1–100 ditolak validator.

---

## 6. Tutup Buku Dua Perangkat
- [ ] **APJ meminta tutup** periode berjalan di HP Utama. Pastikan status `menunggu_konfirmasi` dan HP Pendamping melihat permintaan.
- [ ] **HP Pendamping menolak**: pastikan permintaan dibatalkan dan periode kembali terbuka.
- [ ] **Ulangi minta tutup**, HP Pendamping setuju, lalu APJ menutup. Pastikan status `ditutup` beserta penutup dan tanggalnya.
- [ ] **Tutup ditolak** bila: ada saldo awal draft, ada shift kasir buka, ada outbox belum terkirim, atau ada jurnal tidak konsisten. Uji minimal satu cabang.
- [ ] **Jurnal periode ditutup ditolak:** coba buat jurnal manual bertanggal periode ditutup; pastikan ditolak.
- [ ] **Buka periode baru** manual untuk bulan berikutnya (APJ); pastikan format YYYY-MM divalidasi dan duplikat ditolak.

---

## 7. Sinkronisasi & Konflik Periode
- [ ] Dengan HP Pendamping offline, buat transaksi dummy yang menjurnal; pastikan event tertahan di outbox.
- [ ] Di HP Utama, minta tutup dan tutup periode (HP Pendamping belum konfirmasi: permintaan tidak bisa selesai; ini perilaku yang benar).
- [ ] Konfirmasi dari HP Pendamping setelah online; pastikan outbox kosong diperiksa sebelum tutup.
- [ ] Bila jurnal telat tiba untuk periode tertutup, pastikan ditahan sebagai konflik `periode_tertutup` dan APJ dapat memilih periode tujuan dari daftar periode terbuka.

---

## 8. Regresi Umum
- [ ] Kasir POS, resep, shift, utang PBF, piutang, dan Register NPP masih berjalan normal setelah upgrade.
- [ ] Cetak struk thermal dan cetak dokumen (Nota 80 mm & A4) masih berjalan.
- [ ] Tidak ada regresi sinkronisasi 2 perangkat (pull/push, rekonsiliasi stok).
