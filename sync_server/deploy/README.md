# Panduan Deploy Server Sync Privat (Template Non-Aktif)

Direktori ini berisi template unit `systemd` dan konfigurasi Tailscale Serve tailnet-only. Template ini **tidak** dijalankan otomatis oleh CI atau build agen. Admin memasangnya secara manual di host privat sesuai kebutuhan.

## 1. Persyaratan Host
- Python 3.12+ (tanpa `pip install` atau dependensi eksternal)
- `sqlite3` (bawaan Python) dan opsional `openssl` bila mengaktifkan enkripsi backup AES-256
- Tailscale terhubung ke tailnet privat apotek

## 2. File Environment `/etc/apotek-sync/sync.env`
```ini
APOTEK_SYNC_HOST=127.0.0.1
APOTEK_SYNC_PORT=8787
APOTEK_SYNC_DB=/var/lib/apotek-sync/apotek_sync.db
APOTEK_SYNC_BACKUP_DIR=/var/lib/apotek-sync/backups
APOTEK_SYNC_BOOTSTRAP_SECRET=<isi-secret-acak-minimal-32-karakter>
# Opsional untuk enkripsi backup harian:
# APOTEK_SYNC_BACKUP_PASSPHRASE=<passphrase-kuat>
```

## 3. Publikasi HTTP Privat via Tailscale Serve
Server mengikat khusus `127.0.0.1:8787` dan tidak pernah mengekspos port ke internet publik; koneksi dari perangkat lain tetap terenkripsi WireGuard oleh Tailscale di dalam tailnet:
```bash
sudo tailscale serve --bg --http=8443 http://127.0.0.1:8787
```
Alamat yang dimasukkan di Android (`Pengaturan -> Sinkronisasi 2 Perangkat`) adalah alamat IP Tailscale host, bukan nama MagicDNS:
`http://100.x.y.z:8443` (contoh `http://100.72.10.19:8443`). Cek IP Tailscale host dengan `tailscale ip -4`.

## 4. Uji Restore Backup
```bash
python3 -m sync_server.backup --verify-restore /var/lib/apotek-sync/backups/apotek-sync-YYYYMMDD-HHMMSS.db
```
