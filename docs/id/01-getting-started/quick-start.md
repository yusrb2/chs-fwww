Bahasa: [English](../../en/01-getting-started/quick-start.md) | **Bahasa Indonesia**

# Quick Start

## 1. Tujuan

Menyiapkan aplikasi lokal `chs-fwww` dengan SQLite, menjalankan migrasi awal, dan melayani request HTTP dalam waktu kurang dari dua menit.

## 2. Konsep Dasar

`cli.chs` dikompilasi menjadi binary `./fwww` (CLI developer bergaya Artisan). Tool ini mengorkestrasi `chant build` untuk `main.chs` -> `./app.cgi`, mengompilasi `runtime/` menjadi `./fwww_db` dan `./fwww_httpd`, serta mengelola migrasi database. Variabel environment OS menimpa nilai di `.env` jika keduanya ada.

## 3. Contoh Implementasi

```bash
# 1. Buat konfigurasi lokal
cp .env.example .env

# 2. Kompilasi CLI developer
chant build cli.chs -o fwww

# 3. Terapkan migrasi SQL dan data seed awal
./fwww migrate
./fwww db:seed

# 4. Build dan jalankan server epoll persisten
./fwww serve --fast
```

Di terminal kedua, uji endpoint health, metrics, dan daftar pengguna SSR:

```bash
curl -s http://127.0.0.1:8080/health
curl -i http://127.0.0.1:8080/users
```

## 4. Konfigurasi & Parameter

| Langkah / Perintah | Target / Output Default | Keterangan |
| --- | --- | --- |
| `cp .env.example .env` | `./.env` | Mengatur `APP_ENV=development`, `DB_DRIVER=sqlite`, `DB_TARGET=./app.db` |
| `./fwww migrate` | `./app.db` | Menerapkan `migrations/001_create_users.sql` dan `002_perf_hardening.sql` |
| `./fwww db:seed` | `./app.db` | Memasukkan data contoh dari `seeds/seed.sql` |
| `./fwww serve --fast` | `127.0.0.1:8080` | Build `./app.cgi`, `./fwww_db`, `./fwww_httpd` lalu jalankan worker `epoll` |

## 5. Implikasi Keamanan & Performa

Perintah `./fwww serve --fast` mengompilasi `fwww_httpd` dengan `-O3 -flto -DNDEBUG`, `TCP_NODELAY`, `Arena Allocator`, dan `writev()`. Gunakan `APP_ENV=development` hanya di lokal; ubah ke `APP_ENV=production` dan isi `APP_SECRET` acak sebelum rilis publik.

## 6. Kesalahan Umum

1. **Belum menyalin `.env`:** `connect_db()` akan gagal (`500`) jika `.env` dan variabel env `DB_DRIVER`/`DB_TARGET` sama-sama kosong.
2. **Binary `./fwww` usang setelah mengubah `cli.chs`:** Jalankan ulang `chant build cli.chs -o fwww` setiap kali `cli.chs` diubah.
3. **Port `8080` sudah terpakai:** Ubah `HTTP_PORT` di `.env` sebelum menjalankan `./fwww serve --fast`.

## 7. Verifikasi

```bash
./fwww migrate:status
./fwww test
```

---
Sebelumnya: [Prasyarat Sistem](prerequisites.md) | Berikutnya: [Struktur Proyek](project-structure.md)
