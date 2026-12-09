# Panduan QA Fisik Rilis v0.5.0+8

Dokumen ini adalah daftar uji fisik yang wajib dijalankan pada perangkat Android nyata setelah seluruh job CI GitHub Actions hijau. CI sudah menguji migrasi SQLite `v1–v8`, unit/integration test repository, widget test, dan seluruh logika domain Fase 4 termasuk Register NPP, tetapi belum menguji kamera, Bluetooth, dialog cetak/simpan Android, printer fisik, maupun sinkronisasi antar-HP.

## Prasyarat Uji
- 2 perangkat Android nyata (HP Utama dan HP Pendamping), minimal satu perangkat Android 12+.
- APK rilis `v0.5.0+8` bertanda tangan rilis (`SIGNING_STATUS=RELEASE_SIGNED`).
- Printer thermal Bluetooth 58/80 mm dan printer Wi-Fi/inkjet target (mis. HP DeskJet 2775) bila jalur cetak dokumen akan diuji.
- `sync_server/` versi `v0.5.0` sudah dideploy admin di belakang Tailscale.
- Gunakan **hanya data dummy**. Jangan memakai data pasien, resep, atau transaksi asli.

---

## 1. Upgrade Database `v7 -> v8`
- [ ] **Upgrade di HP Utama:**
  1. Install APK `v0.5.0+8` di atas database dummy `v0.5.0` skema `v7` (rebuild PR #8). Perangkat lama `v0.4.1+7`/`v6` ikut menaikkan skema berantai sampai `v8`.
  2. Buka aplikasi dan pastikan tidak ada crash saat upgrade.
  3. Cek di Pengaturan/Diagnostik bahwa versi skema menjadi `8`.
  4. Verifikasi data lama utuh: master obat, batch, saldo stok, transaksi, pembelian, SP, stok opname, resep, shift, utang, dan piutang.
  5. Pastikan tab **Resep**, **Keuangan**, dan **Shift** masih tampil, dan tombol **Register NPP** tersedia di Beranda.
- [ ] **Temuan QA Putaran 4–6 (kompatibilitas kandidat v7):**
  1. Upgrade fixture v7 lengkap dan dua fixture kandidat v7: putaran 1 tanpa `status_bayar`, `total_tagihan`, `dibayar_dp`, `sisa_piutang`; putaran 2/3 tanpa `piutang.retur_offset_awal`.
  2. Pastikan aplikasi terbuka, semua kolom kompatibilitas tersedia, dan piutang/offset retur tetap benar setelah migrasi.
  3. Pada data Tempo yang diretur sebagian, pastikan `status_bayar = 'retur_sebagian'` diterima, bukan ditolak `CHECK constraint`; transaksi Tempo tanpa retur tetap `belum_lunas`.
- [ ] **Migrasi Ulang Aman (Idempoten):**
  1. Tutup lalu buka ulang aplikasi 2 kali.
  2. Pastikan trigger append-only `mutasi_stok` tetap aktif: percobaan edit/hapus baris mutasi dari database uji harus ditolak.
  3. Pastikan tidak ada error `no such table` atau `no such column`, dan jumlah baris `mutasi_stok` tidak bertambah otomatis.

---

## 2. Shift Kasir, RBAC, dan PIN
- [ ] **Buat Pengguna Awal:**
  1. Buka tab **Shift > Pengguna > Tambah Pengguna**.
  2. Buat APJ dummy dengan nama, PIN 6 digit, nomor SIPA, dan masa berlaku SIPA.
  3. Buat Apoteker Pendamping dengan SIPA aktif, TTK, dan Kasir dummy.
  4. Pastikan APJ tanpa nomor SIPA ditolak.
- [ ] **PIN dan Penguncian:**
  1. Salah PIN 5 kali pada satu akun dan pastikan akun terkunci minimal 5 menit.
  2. Setelah masa kunci habis, PIN benar harus diterima dan penghitung gagal kembali nol.
  3. Pastikan tidak ada PIN polos yang tampil di daftar pengguna, log, atau file database.
- [ ] **Buka Shift:**
  1. Buka tab **Shift**, pilih kasir, isi modal awal, dan masukkan PIN.
  2. Pastikan shift muncul dengan nomor `SFT-...` dan status **Buka**.
  3. Coba buka shift kedua di perangkat yang sama: harus ditolak dengan pesan shift aktif masih ada.
- [ ] **Tutup Shift dan Selisih Kas:**
  1. Lakukan 1 penjualan tunai dummy di Kasir pada shift aktif.
  2. Buka tutup shift dan isi kas fisik berbeda dari ekspektasi tanpa catatan: harus ditolak.
  3. Isi catatan selisih lalu tutup shift: status menjadi **Ditutup**, selisih tersimpan, dan berita acara dapat dicetak.
  4. Jika shift memuat obat terkendali, pastikan selisih kas mewajibkan otorisasi APJ dengan PIN.
- [ ] **Batas RBAC:**
  1. Login sebagai Kasir, coba lakukan skrining resep atau peracikan: harus ditolak.
  2. Coba tutup shift milik kasir lain: harus ditolak.
  3. Login sebagai TTK, pastikan penjualan obat bebas berjalan, tetapi SP dan pengelolaan pengguna ditolak.
  4. Buka **Jejak Otorisasi** dan pastikan aksi buka/tutup shift, pembuatan pengguna, dan otorisasi APJ tercatat.

---

## 3. Resep, Skrining, dan Racikan
- [ ] **Resep Baru dan Skrining:**
  1. Buka tab **Resep > Resep Baru**, isi identitas pasien/dokter dummy, tambah item obat keras.
  2. Simpan draft dan pastikan nomor `RSP-...` terbentuk.
  3. Lakukan skrining 3 aspek. Saat salah satu status **Tidak Sesuai**, kosongkan catatan: simpan harus ditolak.
  4. Lengkapi catatan dan set status tujuan **Terskrin**. Pastikan nama apoteker yang melakukan skrining tersimpan.
- [ ] **Peracikan dan Stok FEFO:**
  1. Tandai item sebagai racikan, buat racikan puyer/kapsul/salep/sirup dummy.
  2. Pastikan sediaan steril ditolak.
  3. Simpan racikan dan cek stok bahan berkurang sesuai qty, dengan baris mutasi `pemakaian_racikan` pada batch ED terdekat.
  4. Coba racikan dengan qty melebihi stok: harus ditolak tanpa mengurangi stok.
- [ ] **BUD dan Etiket:**
  1. Verifikasi BUD mengikuti batas terpendek: praktik USP 795, batas produksi awal, dan ED bahan.
  2. Untuk suspensi/emulsi pastikan etiket menampilkan **Kocok Dahulu**.
  3. Untuk obat luar/suntik pastikan warna etiket **Biru**, obat dalam **Putih**.
  4. Cetak etiket dan pastikan tanggal BUD, aturan pakai, dan cara simpan terbaca.
- [ ] **Serah ke Kasir dan Salinan Resep:**
  1. Setelah resep terskrin, gunakan aksi **Serahkan ke Kasir** dan pastikan Kasir terbuka dengan resep terpilih.
  2. Selesaikan penjualan dan pastikan nota tertaut ke resep.
  3. Buat salinan/iter sebagai non-APJ: harus ditolak. Ulangi sebagai APJ: harus berhasil dan tercatat.

---

## 4. Utang PBF dan Piutang Pelanggan
- [ ] **Utang PBF Tempo:**
  1. Buat faktur PBF dummy dengan metode **Tempo** dan tanggal jatuh tempo, lalu posting.
  2. Buka **Keuangan > Utang PBF** dan pastikan sisa utang sama dengan total faktur.
  3. Catat cicilan pembayaran sebagian: sisa berkurang dan riwayat bertambah.
  4. Coba bayar melebihi sisa: harus ditolak.
  5. Catat potongan retur dengan nomor BA dan nama APJ: sisa berkurang, tetapi nominal faktur tidak berubah.
  6. Verifikasi kelompok aging berubah sesuai tanggal acuan perangkat.
- [ ] **Piutang Pelanggan:**
  1. Buat piutang dari transaksi berstatus **Selesai**.
  2. Pastikan nama, nomor HP, dan alamat wajib diisi, serta jatuh tempo tidak boleh sebelum tanggal nota.
  3. Catat pembayaran parsial: status tetap **Aktif** dan sisa berkurang.
  4. Lunasi sisa: status menjadi **Lunas** dan transaksi ganda untuk nota yang sama ditolak.
  5. Filter status **Aktif/Lunas** harus menampilkan data yang sesuai.

---

## 5. Sinkronisasi 2 Perangkat dengan Skema v8
- [ ] **Snapshot dan Pairing:**
  1. Di HP Utama, unggah data awal lalu **Sinkronkan Sekarang**.
  2. Pair HP Pendamping (fresh install `v0.5.0+8`) dan sinkronkan.
  3. Pastikan pengguna, shift, resep, racikan, utang, piutang, dan audit tersinkron tanpa error FK.
  4. Pastikan tombol inisialisasi nonaktif di HP Pendamping.
- [ ] **Konflik dan Idempotensi:**
  1. Buat resep dan pembayaran utang dummy di kedua HP saat offline, lalu sinkronkan.
  2. Pastikan tidak ada duplikasi nomor dokumen atau baris pembayaran ganda.
  3. Buka layar Rekonsiliasi dan pastikan tidak ada tiket konflik palsu.
  4. Ulangi sinkronisasi 2 kali dan pastikan jumlah baris tidak bertambah.

---

## 6. Cetak Etiket, Berita Acara Shift, dan Regresi Cetak Lama
- [ ] **Etiket Racikan:** cetak etiket dari detail resep, baik jalur thermal maupun dokumen PDF, dan verifikasi BUD serta flag kocok dahulu.
- [ ] **Berita Acara Shift:** cetak dokumen tutup shift dan pastikan ringkasan tunai, non-tunai, retur, void, modal, kas fisik, dan selisih sesuai layar.
- [ ] **Regresi Nota dan Dokumen Lama:**
  1. Cetak nota 80 mm dan A4 dari transaksi baru yang tertaut resep.
  2. Cetak ulang nota lama hasil migrasi `v6 -> v7`.
  3. Cetak SP dan BA Stok Opname lama untuk memastikan layout tidak berubah.
- [ ] **Kegagalan Printer:** matikan printer di tengah proses dan pastikan transaksi/resep/pembayaran yang sudah tersimpan tidak hilang.

---

## 7. Register NPP (Obat Terkendali) dan Ekspor CSV
- [ ] **Akses dan RBAC:**
  1. Buka tombol **Register NPP** di Beranda.
  2. Coba buka dengan akun Kasir atau TTK: harus ditolak dengan pesan peran tidak berwenang.
  3. Buka dengan APJ atau Apoteker Pendamping aktif dan PIN 6 digit benar: register tampil.
  4. Coba PIN salah 5 kali: akun terkunci sesuai aturan PIN.
- [ ] **Snapshot Immutable dan Isi Kolom:**
  1. Siapkan penjualan dummy Narkotika/Psikotropika dan Prekursor (dengan bentuk sediaan dan kekuatan terisi pada master).
  2. Buka Register NPP dan pastikan baris memuat nama obat, bentuk sediaan, kekuatan, golongan, nomor batch, ED, jumlah, arah mutasi (Masuk/Keluar/Pindah Lokasi), tanggal, nomor dokumen (faktur/TRX/nomor resep), tujuan penyerahan, identitas pasien, petugas, serta saldo aktif, saldo karantina, dan total setelah transaksi.
  3. Ubah nama obat atau bentuk sediaan di master, lalu buka ulang register: baris lama **tidak berubah**.
  4. Pastikan transaksi baru setelah perubahan master memakai identitas obat yang baru.
- [ ] **Filter Golongan dan Periode + Saldo:**
  1. Pilih filter **Narkotika**, **Psikotropika**, **Prekursor**, dan **Semua NPP**; pastikan tiap golongan hanya menampilkan obatnya.
  2. Pilih periode yang dimulai setelah saldo awal; pastikan **Saldo Awal** dan **Saldo Akhir** masing-masing memisahkan aktif (layak guna), karantina, dan total penguasaan, serta konsisten dengan jumlah mutasi tiap lokasi.
  3. Pindahkan satu unit batch dari aktif ke karantina; pastikan baris **Pindah ke Karantina** menampilkan jumlah pada kedua kolom mutasi, saldo aktif turun satu, saldo karantina naik satu, dan total tidak berubah. Retur pelanggan ke karantina juga harus menambah saldo karantina tanpa menambah saldo aktif.
  4. Pilih tanggal awal melebihi tanggal akhir: harus ditolak dengan pesan validasi.
- [ ] **Ekspor CSV:**
  1. Tekan **Ekspor CSV** dan simpan berkas lewat dialog Android.
  2. Buka di aplikasi spreadsheet: header memuat seluruh unsur Pasal 86 ayat (2), angka tanpa format desimal, dan nama obat bertanda koma/kutip tetap utuh (RFC 4180).
  3. Pastikan berkas memakai BOM UTF-8 sehingga karakter non-ASCII terbaca benar.
  4. Batalkan dialog simpan: aplikasi menampilkan pesan ekspor dibatalkan tanpa error.
- [ ] **Sinkronisasi Register 2 Perangkat:**
  1. Ulangi skenario Register NPP pada HP Utama dan HP Pendamping setelah sinkronisasi.
  2. Pastikan jumlah baris register identik di kedua perangkat dan tidak ada baris ganda.
  3. Jalankan **Sinkronkan Sekarang** 2 kali lagi: jumlah baris dan saldo register tidak berubah.

---

## Catatan Penyelesaian QA Fisik
- Tanggal uji: `____-__-__`
- Penguji: `____________________`
- Model HP Utama & versi Android: `____________________`
- Model HP Pendamping & versi Android: `____________________`
- Printer fisik yang diuji: `HP DeskJet 2775 / Thermal 58/80 mm (opsional)`
- Hasil akhir: `[ ] LULUS` / `[ ] PERLU PERBAIKAN` (lampirkan catatan temuan bila ada).
