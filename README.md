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
| **Hotfix & Audit Keandalan + Cetak Dokumen** | `v0.4.1+7` | Siap Audit QA | Perbaikan 8 temuan audit (F1-F4, B5-B8) & 4 carryover: snapshot sync kausal tanpa FK/konflik palsu, tahan batch negatif tanpa merusak batch sehat, hardening keamanan `sync_server/`, anti double-tap form/kasir, barcode GTIN-14/EAN-13 dua arah & QR BPOM, cetak dokumen PDF Android System Print (Nota 80 mm & A4 untuk printer Wi-Fi seperti HP DeskJet 2775), serta pembersihan izin Bluetooth Android 12+. |

## Arsitektur & Invarian Inti

1. Uang Rupiah dan kuantitas stok diproses sebagai bilangan bulat, tanpa floating point.
2. Saldo stok berasal dari buku mutasi append-only per batch dan ED, dengan alokasi FEFO.
3. Dokumen final dan mutasi dilindungi trigger immutable; draft tetap dapat diedit sesuai aturan domain.
4. Fitur sinkronisasi menjaga data lokal offline-first dan tidak menghapus atau menimpa mutasi.
5. Pengujian memakai data dummy, tanpa data pasien atau transaksi asli.

## Cakupan Fitur (Fase 0 – Fase 3)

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

## Struktur Direktori
- `lib/domain/`: enum farmasi/kasir/pembelian/opname/sync, model data, aturan validasi, HLC clock, kalkulator FEFO, pembayaran, retur (`BigInt`), dan pembelian (`BigInt`), parser ED/barcode, serta pemformat struk ESC/POS.
- `lib/data/`: skema SQLite `v1–v6` + trigger append-only/immutable (`schema.dart`, `app_database.dart`), repository domain (`obat`, `stok`, `transaksi`, `pengaturan`, `supplier`, `pembelian`, `stok_opname`, `sync`), helper sync DB, dan seeder data dummy.
- `lib/services/`: layanan scanner barcode, printer thermal Bluetooth, layanan cetak dokumen PDF Android System Print (`document_printer_service.dart`, `receipt_pdf_layout.dart`), dan `HttpSyncClient` (`dart:io`).
- `docs/`: panduan pengujian fisik perangkat & printer (`docs/qa-fisik-v041.md`).
- `lib/ui/`: tema aplikasi, widget kepatuhan farmasi, shell 5 tab (`Kasir`, `Stok & Obat`, `Pembelian`, `Riwayat`, `Pengaturan`), layar `SyncScreen`, `SyncReconciliationScreen`, serta banner peringatan konflik sync.
- `sync_server/`: server REST/JSON Python 3.12 stdlib murni (`server.py`, `storage.py`, `backup.py`), template deployment (`deploy/`), dan suite uji (`tests/test_sync_server.py`, `tests/test_backup.py`).
- `test/`: unit test domain (`test/domain/`), integration test SQLite & sync 2 perangkat (`test/data/`), serta widget test (`test/ui/`).

## CI/CD, Pengujian, & Penandatanganan Rilis Android
Workflow `.github/workflows/ci.yml` berjalan otomatis pada `push`, `pull_request` ke `main`, dan tag `v*`:
1. **Job `analyze_and_test`:**
   - `flutter pub get`
   - `flutter analyze --fatal-infos --fatal-warnings`
   - `flutter test` (seluruh unit, integrasi SQLite, migrasi `v1–v6`, sync 2 perangkat, dan widget test)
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
- **Batas Verifikasi Otomatis:** CI memverifikasi analisis statis, unit/integration/widget test Flutter (SQLite FFI), unittest server Python, dan integritas tanda tangan APK. Pengujian fisik pada perangkat Android nyata (kamera barcode, Bluetooth thermal printer, cetak langsung ke HP DeskJet 2775 lewat Android System Print, serta jaringan Tailscale antar-HP) belum dijalankan oleh CI dan harus diverifikasi memakai daftar uji di [docs/qa-fisik-v041.md](docs/qa-fisik-v041.md).
