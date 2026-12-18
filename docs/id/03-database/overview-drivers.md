Bahasa: [English](../../en/03-database/overview-drivers.md) | **Bahasa Indonesia**

# Ikhtisar Driver Database

## 1. Tujuan

Menjelaskan kontrak database C pluggable (`runtime/fwww_db.h`) yang mendukung SQLite, PostgreSQL, dan MySQL/MariaDB melalui `.env` dan `./fwww build --db=`.

## 2. Konsep Dasar

`lib/fwww.chs` meneruskan query parameterized (`?`) ke `./fwww_db` (`runtime/fwww_db_cli.c`), yang hanya menautkan **satu** implementasi driver:
- `sqlite` (`runtime/fwww_sqlite.c`, `-lsqlite3`): 1 koneksi persisten per worker, WAL, `busy_timeout=5000`, cache 16 *prepared statement*.
- `postgres` (`runtime/fwww_pg.c`, `-lpq`): mengonversi `?` menjadi `$1, $2, ...` (`pg_rewrite_placeholders`) dengan melewati literal string, plus worker thread-pool `DB_POOL_THREADS` + `eventfd` untuk `epoll`.
- `mysql` (`runtime/fwww_mysql.c`, `-lmariadb`): memakai `MYSQL_STMT` + worker thread-pool `DB_POOL_THREADS` + `eventfd`.

Jika `./fwww_db` belum dibuild, `lib/fwww.chs` otomatis fallback ke binary CLI (`sqlite3`, `psql`, `mysql`) tanpa `/bin/sh`.

## 3. Contoh Implementasi

```bash
# Build SQLite (default)
./fwww build --db=sqlite

# Build PostgreSQL (membutuhkan libpq-dev)
./fwww build --db=postgres

# Build MySQL / MariaDB (membutuhkan libmariadb-dev)
./fwww build --db=mysql
```

Konfigurasi `.env` untuk PostgreSQL/MySQL:

```ini
DB_DRIVER=postgres
DB_HOST=127.0.0.1
DB_PORT=5432
DB_NAME=app
DB_USER=postgres
DB_PASS=secret
DB_POOL_THREADS=4
```

## 4. Konfigurasi & Parameter

| Driver | Sumber C | Flag Linker | Penanganan Placeholder | Model Konkurensi |
| --- | --- | --- | --- | --- |
| `sqlite` | `fwww_sqlite.c` | `-lsqlite3` | `?` native | 1 koneksi persisten + WAL + stmt cache |
| `postgres` | `fwww_pg.c` | `-lpq` | Konversi `?` -> `$1,$2,...` | Pool `pthread` (`DB_POOL_THREADS`) + `eventfd` |
| `mysql` | `fwww_mysql.c` | `-lmariadb` | `?` native (`MYSQL_STMT`) | Pool `pthread` (`DB_POOL_THREADS`) + `eventfd` |

## 5. Implikasi Keamanan & Performa

Seluruh driver mengikat parameter terpisah dari struktur SQL tanpa `/bin/sh` (`[E006]`), menutup celah SQL injection secara struktural sambil menjaga ukuran binary tetap kecil.

## 6. Kesalahan Umum

1. **Mengubah `DB_DRIVER` di `.env` tanpa rebuild `./fwww_db`:** Jalankan `./fwww build --db=<driver>` setiap berpindah driver.
2. **Mencoba build `postgres`/`mysql` tanpa header dev:** Pasang `libpq-dev` atau `libmariadb-dev` terlebih dahulu.

## 7. Verifikasi

```bash
./fwww_db ping sqlite ./app.db
curl -s http://127.0.0.1:8080/health
```

---
Sebelumnya: [Penanganan Error](../02-core-concepts/error-handling.md) | Berikutnya: [Migrasi dan Seed](migrations-and-seeds.md)
