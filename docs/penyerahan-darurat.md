# Pemeriksaan saat riwayat pengambilan obat belum pasti


**Draf untuk telaah APJ, Lead dan QA.** Implementasi menunggu keputusan APJ dan Lead. Selesainya uji pembatalan tidak mengaktifkan jalur ini. Rilis v0.17.0 tetap TAHAN.

## Batas keputusan

Satu resep hanya boleh menghasilkan satu penyerahan. Kejadian memiliki nomor sendiri untuk penelusuran. Nomor ini tidak memberi hak menyerahkan obat lagi. Jangan membuat nota kedua, jenis dokumen “nota darurat”, salinan pengganti, pengembalian dana otomatis atau membuka hak lama.

**Keputusan sementara yang berlaku menggantikan izin bersyarat sebelumnya.** Pada tiket ambigu, satu-satunya tindakan yang diusulkan ialah **Catat pemeriksaan**. Hanya apoteker dengan PIN benar boleh mencatat pemeriksaan, rujukan dan eskalasi ke APJ. PIN hanya mengesahkan catatan. Hak lama tetap terkunci.

Baik melalui layar maupun panggilan langsung, tidak boleh ada penyerahan, permintaan debit, pembayaran, nota, pengembalian dana otomatis, perubahan kas, jurnal atau mutasi stok baru. Periksa batas ini sejak percobaan pertama, setelah buka ulang dan setelah sinkronisasi. Bukti hilang atau bertentangan membuat kasus tetap ditahan. Ketiadaan rekaman atau saksi tidak membuktikan obat belum keluar.

### Syarat minimum untuk diajukan kepada APJ

1. Bukti independen mutakhir memastikan obat belum diserahkan.
2. Pembayaran asal dipastikan belum tertagih dan tidak ada debit tertunda.
3. Hak tunggal lintas perangkat dapat dibuktikan dan tidak ikut dipulihkan dari cadangan.

Ketiganya harus terpenuhi bersama. Pemenuhan syarat hanya memungkinkan telaah APJ. Aktivasi dan implementasi tetap menunggu keputusan APJ dan Lead.

[PP 28/2024 di JDIH Kemenkes](https://jdih.kemkes.go.id/documents/peraturan-pemerintah-nomor-28-tahun-2024) dan [panduan resmi DKI tentang Pasal 922 ayat (1)](https://jaksimpus.jakarta.go.id/panduan-penggunaan/telaah-resep) menjadi rujukan syarat resep dan apoteker untuk obat keras, narkotika dan psikotropika. Larangan jalur darurat di bawah adalah kebijakan produk. Rujukan tersebut tidak dijadikan izin pengecualian.

## Layar pemeriksaan

1. **Tiket resep.** Tampilkan nomor resep, pasien, status lokal, bukti terakhir dan waktu sinkron. Tampilkan **Catat pemeriksaan** hanya bagi apoteker pada tiket ambigu terbuka ketika penyerahan maupun kehilangan belum terbukti. Verifikasi PIN apoteker dan ikat persetujuan ke petugas serta isi formulir. Tolak akses langsung dari kasir. Resep final, dibatalkan, sudah diserahkan, tiket selesai atau kejadian yang sudah ada hanya dapat ditinjau. Jangan paksa perubahan di perangkat final.
2. **Pemeriksaan.** Wajib isi alasan kegentingan klinis setelah membuang spasi tepi, ID dan nama pasien yang cocok dengan resep, nomor resep fisik, ID resep dan tiket asal. Catat sumber yang dicari beserta hasil per sumber (CCTV, kas/EDC, saksi, pernyataan pasien). “Tidak ada” sah sebagai hasil eksplisit. Kolom kosong ditolak. Simpan ringkasan seperlunya tanpa nomor kartu, PIN atau rekaman CCTV.

## Lampiran usulan yang ditunda

Seluruh rincian berikut tentang penyerahan, batas jumlah, pembayaran dan pengujian transaksi hanya untuk telaah desain masa depan. Tidak ada jalur transaksi yang diizinkan saat riwayat ambigu. Skenario satu debit menguji kegagalan sesudah debit eksternal pada simulasi terpisah. **Catat pemeriksaan** selalu mensyaratkan nol panggilan debit.

3. **Rincian obat.** Tiap baris memuat ID produk, nama, kekuatan, bentuk, golongan terverifikasi, batch, tanggal kedaluwarsa (ED), jumlah dan satuan dasar. Blokir seluruh tindakan jika ada narkotika, psikotropika, obat keras tertentu yang dilarang, golongan meragukan atau daftar klasifikasi belum tersedia. Tampilkan “Tahan penyerahan. Arahkan pasien ke dokter atau fasilitas kesehatan.” Tetap wajib memeriksa resep yang sah untuk obat yang mensyaratkannya.
4. **Jumlah.** Tampilkan “Hanya untuk kebutuhan mendesak sampai resep atau kontrol berikutnya. Jangan serahkan satu kemasan besar.” Apoteker mencatat tanggal acuan, dasar kebutuhan dan batas unit. Jumlahkan seluruh baris produk lintas batch setelah konversi. Wajib positif, tidak melebihi kebutuhan maupun sisa yang sah, dan kurang dari isi kemasan besar. Jika batas, jenis kemasan atau konversi tidak pasti, tahan tindakan. Jangan menghitung dosis secara otomatis.
5. **Konfirmasi.** Pisahkan catatan pemeriksaan dari kejadian penyerahan aktual. Tampilkan nomor kejadian, resep asal, rincian, metode pembayaran terpisah, jumlah Rupiah bulat dan referensi pembayaran unik. Tinjau ulang PIN jika isi berubah. Hanya setelah tindakan sah tercatat, tampilkan **penyerahan darurat, nota asal belum terkonfirmasi**. Jangan beri label tersebut pada pemeriksaan saja. Tidak ada tombol cetak atau bayar ulang.
6. **Tugas apoteker.** Tampilkan kasus terbuka, petugas, APJ yang diberi tahu, waktu pemberitahuan dan tenggat. Ingatkan saat akhir shift. Jika belum selesai, terus tampilkan lintas shift dan setelah buka ulang, tandai terlambat setelah akhir hari kerja berikutnya menurut kalender apotek. Bila kalender belum tersedia, pertahankan pengingat sejak akhir shift. Jangan tutup otomatis.
7. **Rekonsiliasi.** Apoteker dengan PIN memilih satu hasil untuk riwayat asal, “terbukti belum diserahkan”, “terbukti hilang” atau “tetap tidak pasti”. Wajib isi objek yang diperiksa, alasan, bukti, nama APJ dan waktu pemberitahuan. Tutup tugas dengan hasil itu dan pertahankan kunci. Bila muncul bukti penyerahan asal yang bertentangan, eskalasi ke APJ tanpa memaksakan hasil palsu.

### Penyimpanan dan kondisi gagal

- SQLite menyimpan ID kejadian UUID, nomor tampil unik, ID resep, tiket, perangkat, shift, rincian obat dan bukti. Satu kejadian per ID resep, satu pembayaran per ID kejadian. Riwayat audit ditambah per tindakan dengan waktu dan zona, ID serta nama apoteker, alasan, hasil pencarian, APJ, status awal dan akhir. Batasi akses identitas. Jangan tulis data pasien ke log, notifikasi atau data uji.
- Sebelum menyimpan, baca ulang status, kewenangan, bukti, golongan dan saldo. Bila perangkat lain sudah final atau hak tunggal tidak dapat dipastikan, tahan. Dua SQLite offline atau pemulihan seluruh izin dari cadangan dapat lolos pemeriksaan lokal masing-masing. UUID dan indeks lokal saja tidak menjamin satu penyerahan fisik. Perlu bukti independen mutakhir yang tidak ikut dipulihkan dan mekanisme reservasi tunggal lintas perangkat sebelum aktivasi. Tidak ada server baru dalam brief ini.
- Untuk tindakan yang kelak disetujui, simpan kejadian, pembayaran terpisah dengan kedua rujukan, kas shift, jurnal seimbang, mutasi keluar ber-UUID per batch sah dengan ED terdekat dahulu (FEFO), audit, tugas dan antrean sinkron dalam satu transaksi lokal. Hitung saldo dari mutasi. Pertahankan nota, pembayaran dan jejak asal. Tolak stok kurang atau kedaluwarsa. Jangan serahkan sebelum hasil pasti.
- Jika pembayaran eksternal tidak pasti atau penyimpanan gagal, tahan percobaan ulang dan periksa referensi bersama APJ. Pembatalan SQLite tidak membatalkan EDC. Saat sinkron, kiriman identik tidak menambah efek. ID kejadian berbeda pada resep sama masuk pemeriksaan tanpa menerapkan efek kedua atau menimpa fakta lokal.

### Kriteria terima untuk GitHub Actions

Gunakan data sintetis. Bandingkan isi tabel sebelum, segera sesudah, setelah dua pembukaan ulang dan dua sinkronisasi dua arah. “Tanpa efek” berarti tidak ada nota, penyerahan, pembayaran, perubahan kas, mutasi atau jurnal tambahan dan hak lama tetap terkunci. Audit penolakan dan penghitung PIN diperiksa terpisah.

| Uji | Hasil yang harus dibuktikan |
|---|---|
| Kasir, PIN salah, tiket final, tiket ditutup saat formulir terbuka, panggilan langsung | Semua ditolak tanpa efek. Hanya apoteker pada tiket ambigu dapat masuk dengan PIN benar. |
| Kosongkan satu kolom wajib bergantian, alasan spasi, pasien berbeda, ubah jumlah sesudah PIN | Simpan diblokir pada setiap kasus. Hasil pencarian “tidak ada” bisa dicatat tanpa mengizinkan pembayaran. |
| Satu obat terlarang di antara dua obat biasa, tiap golongan terlarang dan golongan kosong | Seluruh tindakan ditahan tanpa efek dan rujukan terlihat. |
| Contoh sintetis batas 4 unit, kemasan besar 10 | 0 dan 5 ditolak. 4 lolos pemeriksaan jumlah saja. Dengan batas 12, pecahan 6 + 4 ditolak sebagai satu kemasan besar. |
| Dua perangkat terputus, salinan lengkap pra-bayar atau bukti tidak pasti | Pemeriksaan tersedia, nol penyerahan dan tagihan baru. Perangkat final tidak berubah. |
| Jalur sah setelah persetujuan desain, ketuk dua kali dan kirim ulang | Tepat satu kejadian, satu pembayaran terpisah terhubung ke resep dan kejadian, satu tugas, nol nota baru. Label persis sesuai layar. Kas sesuai pembayaran tunai dan debit sama dengan kredit per jurnal. |
| Dua batch sah berisi 2 dan 5 unit, permintaan sah 4 unit, satu batch lain kedaluwarsa | Dua mutasi keluar 2 dan 2 dengan UUID berbeda. Saldo 0 dan 3. Batch kedaluwarsa tidak berubah. |
| Gagal commit, EDC tidak pasti, konflik ID antarperangkat | Tidak ada efek lokal parsial atau upaya debit kedua. Riwayat tetap utuh dan kasus meragukan ditahan untuk APJ. |
| Akhir shift, hari libur, akhir hari kerja berikutnya, ketiga hasil penutupan | Satu tugas bertahan sampai ditutup. Lewat tenggat ditandai. Setiap hasil memiliki satu audit penutupan lengkap tanpa membuka hak atau mengubah kas dan stok. |

### Tiga syarat audit sebelum persetujuan

Gunakan layanan pembayaran tiruan dengan catatan panggilan di luar SQLite dan di luar cadangan kedua perangkat. Hitung semua permintaan debit serta debit yang diterima berdasarkan resep dan tindakan asal, termasuk permintaan dengan referensi baru. Jangan menghapus penghitung saat membuka ulang aplikasi. Ambil keadaan awal sebelum setiap skenario. Periksa setiap langkah sebelum dan sesudah sinkronisasi, sehingga pembatalan belakangan tidak menyamarkan efek sementara.

1. **Debit sudah diterima.** Uji dua titik putus terpisah. Pertama, hilangkan respons lalu gagalkan simpan lokal. Kedua, putuskan aplikasi setelah simpan berhasil sebelum konfirmasi tampil. Coba lagi dengan referensi sama lalu berbeda, buka ulang dua kali dan sinkronkan kedua arah. Pada setiap tahap harus ada tepat satu panggilan debit dan satu debit diterima. Kasus pertama tetap ditahan untuk pemeriksaan APJ tanpa efek lokal parsial. Kasus kedua mempertahankan satu hasil tersimpan. Perubahan referensi tidak membuat izin baru.
2. **Dua salinan identik tanpa koneksi.** Pulihkan cadangan lengkap yang sama, termasuk SQLite, .instalasi, .serah, buku bukti dan izin, ke dua perangkat. Dengan PIN apoteker benar, jalankan bersamaan melalui layar di keduanya, lalu ulangi dari keadaan awal melalui fungsi langsung dan kombinasi kedua jalur. Tahan sejak percobaan pertama. Catatan eksternal harus tetap kosong, nol panggilan dan nol debit di kedua perangkat. Periksa juga saat masih offline, setelah buka ulang dan setelah tersambung kembali. Tanpa bukti independen bahwa hanya satu perangkat berhak, keduanya wajib menolak.
3. **Bukti terlambat.** Untuk masing-masing hasil “terbukti belum diserahkan”, “terbukti hilang” dan “tetap tidak pasti”, uji bukti yang tiba sebelum penutupan serta bukti yang tiba sesudahnya. Kirim ulang bukti yang sama lintas shift dan perangkat, termasuk dengan ID kiriman baru. Cocokkan berdasarkan identitas bukti asal. Tepat satu jejak untuk setiap bukti berbeda. Eskalasi APJ, waktu, penerima dan kaitan ke kasus harus bertahan setelah penutupan, buka ulang dan sinkronisasi. Jangan timpa hasil yang sudah tercatat atau paksa penutupan yang bertentangan dengan bukti.

Semua percobaan ulang dan kedatangan bukti hanya boleh menambah jejak pemeriksaan yang diperlukan. Hak tetap terkunci. Tidak boleh ada penyerahan, tagihan, pengembalian dana otomatis, nota atau perubahan tambahan pada kas, jurnal dan stok per batch serta ED.

Belum ada hasil uji fitur. Uji sintetis tidak membuktikan pengambilan fisik pasien. Sebelum implementasi, Lead dan APJ perlu menetapkan dasar tindakan ketika riwayat ambigu, daftar obat dan kemasan, sumber kalender kerja serta penanganan bukti asal yang muncul belakangan.
