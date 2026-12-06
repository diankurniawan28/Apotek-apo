# Apotek Pribadi (Fase 0)

Aplikasi manajemen master obat, batch, tanggal kedaluwarsa (ED), dan buku mutasi stok offline-first berbasis Flutter dan SQLite.

## Cakupan Fase 0
- **Master Obat (Farmasi RI)**: pemisahan `bentuk_sediaan` dan `kekuatan`, pemisahan `golongan_obat` (12 golongan) dan `jenis_sp` (5 jenis SP), kunci otomatis `wajib_resep` dan `lemari_khusus_npp` untuk Narkotika/Psikotropika, kondisi suhu penyimpanan FI VI, satuan bertingkat dengan `faktor_ke_dasar` integer, serta soft-archive (`is_aktif`) tanpa hard-delete.
- **Uang & Stok Eksak**: semua nominal uang bertipe `int` Rupiah (`>= 0`, tanpa `double`/`float`); semua stok dan mutasi bertipe `int` dalam satuan dasar.
- **Buku Mutasi Append-Only & Batch FEFO**: saldo batch dihitung dari `SUM(efek_stok_*)` pada `mutasi_stok` (dilindungi trigger SQLite `BEFORE UPDATE` dan `BEFORE DELETE`), alokasi keluar FEFO memblokir `tanggal_ed <= hari_ini`, tie-breaker FIFO (`tanggal_masuk`, `nomor_batch`, `id`), serta alur karantina, retur pelanggan karantina, dan pemusnahan wajib No. BAP.

## Struktur Direktori
- `lib/domain/`: enum farmasi, model data, aturan validasi, parser tanggal ED `MM/YYYY` (termasuk kabisat), kalkulator FEFO, dan evaluator alert.
- `lib/data/`: skema SQLite + trigger, abstraksi factory database (`sqflite` untuk Android, `sqflite_common_ffi` untuk desktop/tes), repository obat dan stok, serta seeder contoh data dummy.
- `lib/ui/`: tema dan layar ramah layar HP (Beranda + kartu klik-filter, Form Tambah/Edit Obat, Detail Obat 3 tab, Form Stok Masuk, Form Keluar FEFO).
- `test/`: unit test, integration test SQLite nyata (`sqflite_common_ffi`), dan widget smoke test.

## CI/CD & Penandatanganan Rilis Android
Workflow `.github/workflows/ci.yml` berjalan otomatis pada `push`, `pull_request` ke `main`, dan tag `v*`:
- **PR / branch biasa** saat 4 GitHub Secrets belum diisi: menjalankan `flutter analyze`, `flutter test`, dan `flutter build apk --release` dengan debug signing fallback (`apotek-app-pr-debugsigned.apk`, log `SIGNING_STATUS=DEBUG_FALLBACK_NO_RELEASE_KEYSTORE`).
- **Release signing**: membutuhkan 4 GitHub Secrets berikut di Settings -> Secrets and variables -> Actions:
  1. `ANDROID_KEYSTORE_BASE64`
  2. `ANDROID_KEYSTORE_PASSWORD`
  3. `ANDROID_KEY_ALIAS`
  4. `ANDROID_KEY_PASSWORD`
- **Tag `v*`**: wajib memiliki ke-4 Secrets di atas; workflow gagal cepat (*fail fast*) jika ada secret yang kosong.
