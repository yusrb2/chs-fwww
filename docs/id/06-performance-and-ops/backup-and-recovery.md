Bahasa: [English](../../en/06-performance-and-ops/backup-and-recovery.md) | **Bahasa Indonesia**

# Backup dan Recovery

## 1. Tujuan

Menyediakan prosedur *hot backup* dan pemulihan yang aman untuk database SQLite WAL, konfigurasi `.env`, dan folder `uploads/`.

## 2. Konsep Dasar

Menyalin `app.db` dengan `cp` saat SQLite berjalan dalam mode `WAL` berisiko meninggalkan transaksi yang masih berada di `app.db-wal`. Gunakan utilitas backup online SQLite (`sqlite3 app.db ".backup ..."`), atau `pg_dump` / `mysqldump` untuk Postgres/MySQL, serta arsipkan `uploads/` dan `.env` di penyimpanan terenkripsi.

## 3. Contoh Implementasi

```bash
# Hot backup SQLite WAL
sqlite3 /opt/chs-fwww/app.db ".backup /backups/app-$(date -u +%Y%m%d).db"

# Arsip file upload
tar -czf /backups/uploads-$(date -u +%Y%m%d).tar.gz -C /opt/chs-fwww uploads/

# Restore snapshot SQLite (hentikan service terlebih dahulu)
sudo systemctl stop chs-fwww
cp /backups/app-20261218.db /opt/chs-fwww/app.db
rm -f /opt/chs-fwww/app.db-wal /opt/chs-fwww/app.db-shm
sudo systemctl start chs-fwww
```

## 4. Konfigurasi & Parameter

| Aset | Tool Backup | Syarat Restore |
| --- | --- | --- |
| SQLite (`app.db`) | `sqlite3 ... ".backup ..."` | Hentikan `fwww_httpd`, hapus `-wal`/`-shm` lama |
| PostgreSQL | `pg_dump -Fc` | `pg_restore` |
| MySQL / MariaDB | `mysqldump --single-transaction` | `mysql < dump.sql` |
| `uploads/` & `.env` | `tar -czf` (terenkripsi) | Pastikan izin & lokasi tetap di luar `public/` |

## 5. Implikasi Keamanan & Performa

Perintah `sqlite3 ".backup"` menyalin halaman database secara konsisten tanpa memutus pembaca aktif. Jangan pernah menyimpan file backup di dalam `public/`.

## 6. Kesalahan Umum

1. **Menyalin `app.db` dengan `cp` tanpa menyertakan `app.db-wal`:** Transaksi terbaru di WAL akan hilang.
2. **Membiarkan `-wal`/`-shm` lama saat menimpa `app.db`:** Selalu hapus `-wal` dan `-shm` sebelum menyalakan ulang server.

## 7. Verifikasi

```bash
sqlite3 /backups/app-20261218.db "PRAGMA integrity_check;"
```

---
Sebelumnya: [Deployment Produksi](deployment.md) | Berikutnya: [Referensi CLI (`./fwww`)](../07-reference/cli-reference.md)
