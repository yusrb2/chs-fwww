Bahasa: [English](../../en/01-getting-started/prerequisites.md) | **Bahasa Indonesia**

# Prasyarat Sistem

## 1. Tujuan

Menjelaskan compiler, header C, dan utilitas sistem yang dibutuhkan untuk membangun serta menjalankan `chs-fwww` pada mode CGI maupun mode persisten `epoll`.

## 2. Konsep Dasar

`chs-fwww` tidak bergantung pada *package manager* atau *framework* pihak ketiga. Compiler `chant` menghasilkan kode C11 yang ditautkan langsung ke library sistem Linux (`libc`, `pthread`, dan satu library klien database terpilih). Utilitas standar (`openssl`, `python3`, `date`) dipanggil langsung tanpa `/bin/sh` melalui `execve()`.

## 3. Contoh Implementasi

Pasang dependensi dasar pada Linux (contoh Debian/Ubuntu):

```bash
sudo apt-get update
sudo apt-get install -y gcc libsqlite3-dev sqlite3 openssl python3
```

Header database opsional (hanya diperlukan jika memakai `DB_DRIVER=postgres` atau `DB_DRIVER=mysql`):

```bash
# Driver PostgreSQL (fwww_pg.c)
sudo apt-get install -y libpq-dev postgresql-client

# Driver MySQL / MariaDB (fwww_mysql.c)
sudo apt-get install -y libmariadb-dev mariadb-client
```

## 4. Konfigurasi & Parameter

| Dependensi | Dipakai Untuk | Catatan |
| --- | --- | --- |
| `chant` (`>= 1.1.0`) | Kompilasi `.chs` -> ELF | Atur `CHANT_BIN` jika tidak ada di `PATH` |
| `gcc` (C11, LTO) | Kompilasi `app.cgi`, `fwww_db`, `fwww_httpd` | Mendukung `-O3 -flto -DNDEBUG` |
| `libsqlite3-dev` + `sqlite3` | Driver SQLite default & migrasi | Wajib untuk `./fwww test` dan `./fwww bench` |
| `openssl` | `password_hash`, `session_id`, `api_token_issue` | Dipanggil bebas shell (`[E006]`) |
| `python3` | `./fwww serve`, `./fwww test`, `./fwww bench`, `api_b64url_*` | Runner pengujian & helper Base64URL |
| `libpq-dev` / `libmariadb-dev` | Driver opsional Postgres / MySQL | Ditautkan hanya saat `--db=postgres` / `--db=mysql` |

## 5. Implikasi Keamanan & Performa

Menautkan hanya satu driver database yang aktif menjaga ukuran `./fwww_db` dan `./fwww_httpd` tetap kecil serta mempersempit permukaan serangan.

## 6. Kesalahan Umum

1. **Hanya memasang `sqlite3` tanpa `libsqlite3-dev`:** Paket `sqlite3` hanya berisi binary CLI, sedangkan kompilasi `fwww_sqlite.c` membutuhkan `<sqlite3.h>` dari `libsqlite3-dev`.
2. **Binary `chant` lama di `PATH`:** Ekspor `CHANT_BIN=/path/to/chant` agar `./fwww` memakai versi compiler yang tepat.

## 7. Verifikasi

```bash
command -v chant gcc sqlite3 openssl python3
pkg-config --modversion sqlite3
```

---
Sebelumnya: [Indeks](../index.md) | Berikutnya: [Quick Start](quick-start.md)
