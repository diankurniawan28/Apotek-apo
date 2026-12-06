# Apotek Pribadi

Aplikasi operasional apotek pribadi **offline-first** berbasis **Flutter** dan **SQLite** yang dirancang khusus untuk alur kerja apotek di Indonesia (Kemenkes / BPOM / CDOB / FI VI).

## Status & Riwayat Fase Pengembangan

| Fase / Rilis | Versi | Status | Ringkasan Cakupan |
| :--- | :--- | :--- | :--- |
| **Fase 0 — Fondasi Master & Mutasi** | `v0.1.0` | Selesai | Master Obat Farmasi RI (12 golongan, 5 jenis SP, satuan bertingkat `int`, kondisi suhu FI VI, soft-archive), batch FEFO + tie-breaker FIFO, buku mutasi `mutasi_stok` append-only, karantina & pemusnahan wajib BAP. |
| **Fase 1 — Kasir POS, Kepatuhan, & Cetak Struk** | `v0.2.0` | Selesai | Kasir POS FEFO, pemindai barcode EAN/GS1/2D BPOM (kamera & USB/Bluetooth HID), kepatuhan penjualan (Resep, OWA, Prekursor/OOT/BT, NPP), riwayat nota, retur pelanggan ke karantina, pembatalan (void) atomik, dan cetak struk Bluetooth ESC/POS (58 mm & 80 mm). |
| **Fase 2 — Pembelian PBF, Surat Pesanan, & Stok Opname** | `v0.3.0` | Selesai | Master Supplier PBF/CDOB/Narkotika, Surat Pesanan (Reguler, Prekursor, OOT, Psikotropika, Narkotika 1-item + terbilang), penerimaan faktur PBF & HPP rata-rata, kontrol Cold Chain (CDOB / PerBPOM 5/2026), reversal faktur, serta Stok Opname multi-mode & Cek Fisik Karantina. |
| **Hotfix Stabilitas** | `v0.3.1` | Selesai | Perbaikan crash lifecycle dialog & pembaruan stabilitas minor pasca-Fase 2. |
| **Gelombang Stabilisasi Audit** | `v0.3.2+5` | Selesai | Penutupan seluruh temuan audit `v0.3.1` (2 P0, 25 P1, 22 P2, dan hardening P3): skema SQLite `v5`, kepatuhan penjualan komposit (R1), Cold Chain multi-zona Kulkas/Beku terpisah (R2), pemisahan saldo unit vs status kualitas tingkat lot (R3), pelunasan faktur tempo, hardening kasir/opname/pembelian, keamanan `allowBackup=false`, dan pengerasan CI/signing Android. Dirilis sebagai `v0.3.2`. |
| **Fase 3 — Sinkronisasi 2 Perangkat (LAN/Offline)** | `v0.4.0` | Direncanakan | Sinkronisasi lokal antar perangkat apotek tanpa cloud wajib. |
| **Fase 4 — Pelaporan Regulasi (SIPNAP, Laporan OOT/Prekursor, Keuangan)** | — | Direncanakan | Ekspor laporan rutin regulasi & pembukuan kas/utang-piutang. |
| **Fase 5 — Manajemen Shift, Multi-Petugas, & Audit Trail Lanjutan** | — | Direncanakan | Kontrol akses petugas, buka/tutup kas per shift, dan rekap selisih kas. |
| **Fase 6 — Backup Terenkripsi & Pemulihan Perangkat** | — | Direncanakan | Ekspor/impor cadangan database lokal terenkripsi. |

## Arsitektur & Invarian Inti

1. **Uang & Stok Eksak (`int` / `BigInt`)**: seluruh nominal Rupiah (`>= 0`) disimpan sebagai `INTEGER` dan dihitung memakai aritmetika bilangan bulat (`int` / `BigInt` largest-remainder untuk pembagian diskon/HPP/retur), tanpa `double`/`float` untuk uang di `lib/domain` dan `lib/data`.
2. **Buku Mutasi Append-Only & FEFO**: saldo aktif dan saldo karantina selalu dihitung dari `SUM(efek_stok_aktif)` dan `SUM(efek_stok_karantina)` pada `mutasi_stok` (dilindungi trigger SQLite `BEFORE UPDATE` & `BEFORE DELETE`). Pengeluaran FEFO otomatis memblokir batch dengan `tanggal_ed <= hari_ini` dan batch berstatus non-aktif (`karantina_lot`, `recall`, `dimusnahkan_lot`).
3. **Pemisahan Saldo Unit vs Status Kualitas Tingkat Lot (R3)**: mutasi unit parsial (`karantina_masuk`, `retur_pbf`, `penarikan_recall`, `pemusnahan`, `stok_opname`) hanya mengubah saldo unit dan tidak pernah otomatis mengunci `status_batch` lot. Pengubahan `status_batch` (`aktif`, `karantina_lot`, `recall`, `dimusnahkan_lot`) dilakukan secara eksplisit untuk kebijakan tingkat lot (mis. Recall BPOM).
4. **Kepatuhan Dispensing Komposit (R1)**: evaluasi kepatuhan pada satu nota mendukung kombinasi item (mis. Prekursor/OOT BT + OWA + Keras Resep / NPP). Penjualan resep wajib mencantumkan No. Resep, Tanggal Resep valid (`<= hari_ini`), Nama Dokter, SIP Dokter, Nama Pasien, serta verifikasi keaslian resep; Prekursor/OOT/BT wajib verifikasi identitas & usia `>= 18 tahun`.
5. **Cold Chain Multi-Zona (R2)**: penerimaan faktur PBF memisahkan suhu zona **Kulkas (`2,0–8,0 °C`)** dan zona **Beku (`-25,0 s.d. -15,0 °C`)** beserta kondisi coolbox/ice pack, VVM, dan catatan kontainer/logger. Deviasi suhu, coolbox bermasalah, atau VVM C/D memblokir posting ke stok aktif.
6. **Skema SQLite `v5`**: mendukung migrasi deterministik `v1 → v2 → v3 → v4 → v5` dengan `PRAGMA foreign_keys = ON` pasca-migrasi, pemeriksaan `PRAGMA foreign_key_check`, trigger immutabilitas dokumen final (`mutasi_stok`, `transaksi`, `transaksi_info_farmasi`, `pembelian`, `stok_opname`), serta transisi terkontrol pelunasan faktur tempo (`belum_lunas → lunas`).
7. **Keamanan Data Android**: `android:allowBackup="false"` untuk mencegah cadangan cloud tak terenkripsi atas data transaksi/pasien, serta proteksi fail-closed pada konfigurasi signing rilis Android.

## Struktur Direktori

```text
lib/
├── data/
│   ├── db/            # Skema SQLite v5, trigger immutabilitas, AppDatabase & migrasi v1..v5
│   ├── repositories/  # Obat, Stok, Transaksi, Supplier, Pembelian/SP, Stok Opname, Pengaturan
│   └── seed/          # Seeder data contoh dummy (tanpa data pasien nyata)
├── domain/
│   ├── enums/         # Enum farmasi, kasir, pembelian, opname, status lot & kepatuhan
│   ├── models/        # Model immutable & pemetaan DB (Obat, Batch, Transaksi, Pembelian, SO, dll.)
│   └── utils/         # Kalkulator Rupiah/BigInt, FEFO, Kepatuhan R1, Cold Chain R2, Barcode GS1/BPOM, Struk & ESC/POS
├── services/          # Layanan native thermal printer Bluetooth Classic (SPP)
└── ui/
    ├── screens/       # Beranda, Kasir, Checkout, Riwayat, Detail Nota, Master Obat, Pembelian/SP, Stok Opname, Pengaturan
    ├── theme/         # Tema UI mobile
    └── widgets/       # Komponen badge farmasi, dialog lifecycle, sticky save bar
android/
└── app/
    ├── build.gradle.kts                      # Konfigurasi build & signing fail-closed
    └── src/main/
        ├── AndroidManifest.xml               # Izin kamera & Bluetooth + allowBackup="false"
        └── kotlin/id/apotekpribadi/app/
            └── MainActivity.kt               # Bridge MethodChannel Bluetooth ESC/POS + timeout write/flush
test/
├── domain/            # Unit test kalkulator, barcode, struk/ESC-POS, aturan farmasi
├── data/              # Integration test SQLite nyata (sqflite_common_ffi) & migrasi v1..v5
└── ui/                # Widget & regression test layar utama
```

## Pengujian, CI/CD, & Penandatanganan APK Android

Seluruh analisis statis, pengujian unit/integrasi/widget, dan build APK Android dijalankan secara otomatis melalui **GitHub Actions** (`.github/workflows/ci.yml`) pada setiap `push`, `pull_request` ke `main`, dan tag `v*`:

- **Job `analyze_and_test`**:
  - `flutter analyze --fatal-infos --fatal-warnings` (wajib 0 issues)
  - `flutter test --reporter expanded` dengan `sqflite_common_ffi` (`libsqlite3-dev`)
- **Job `build_android_apk`**:
  - Membangun `flutter build apk --release` dan memverifikasi integritas `libapp.so` + `SHA256SUMS.txt`.
  - Memerlukan 4 GitHub Secrets di *Settings → Secrets and variables → Actions* untuk penandatanganan rilis:
    1. `ANDROID_KEYSTORE_BASE64`
    2. `ANDROID_KEYSTORE_PASSWORD`
    3. `ANDROID_KEY_ALIAS`
    4. `ANDROID_KEY_PASSWORD`
  - **Isolasi & Fail-Closed**: secret produksi hanya aktif pada konteks repositori tepercaya (tidak pernah pada PR fork eksternal). Tag `v*` wajib `RELEASE_SIGNED`; jika `key.properties` ada tetapi tidak lengkap/hilang keystore-nya, Gradle gagal cepat (*fail-closed*).
  - **Verifikasi Sertifikat**: saat `RELEASE_SIGNED`, CI menjalankan `apksigner verify --print-certs --verbose`, menolak sertifikat `CN=Android Debug`, memverifikasi DN `CN=Apotek Pribadi, OU=Release, O=Dian, C=ID`, dan mencetak sidik jari `SHA-256`.
