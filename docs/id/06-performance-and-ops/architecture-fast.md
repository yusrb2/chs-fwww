Bahasa: [English](../../en/06-performance-and-ops/architecture-fast.md) | **Bahasa Indonesia**

# Arsitektur Mode Cepat

## 1. Tujuan

Menjelaskan arsitektur multi-worker Linux `epoll` di balik perintah `./fwww serve --fast` (`./fwww_httpd`).

## 2. Konsep Dasar

`fwww_net_serve()` melakukan `fork()` sebanyak `WORKER_COUNT` worker, masing-masing mengikat port TCP yang sama dengan `SO_REUSEPORT` sehingga kernel mendistribusikan koneksi `accept4(..., SOCK_NONBLOCK | SOCK_CLOEXEC)` tanpa antrean lock di user-space. Setiap socket klien mengaktifkan `TCP_NODELAY` untuk menghindari jeda Nagle.

Untuk PostgreSQL dan MySQL, `fwww_db_pool_init()` membuat `DB_POOL_THREADS` thread pekerja dan mendaftarkan `eventfd` ke `epoll_wait()` agar query database yang lambat tidak memblokir koneksi lain.

## 3. Contoh Implementasi

```bash
./fwww build --db=sqlite
./fwww serve --fast
```

Flag kompilasi rilis yang dipakai `compile_fwww_httpd()` di `cli.chs`:

```text
gcc -std=c11 -O3 -flto -DNDEBUG -Wall -Wextra -Iruntime -DFWWW_NET_MAIN \
    runtime/fwww_arena.c runtime/fwww_net.c runtime/fwww_sqlite.c \
    -lsqlite3 -lpthread -o fwww_httpd
```

Tambahkan `--native` untuk menyertakan `-march=native` sesuai CPU host.

## 4. Konfigurasi & Parameter

| Kunci `.env` | Default | Keterangan |
| --- | --- | --- |
| `HTTP_PORT` | `8080` | Port TCP tujuan |
| `WORKER_COUNT` | `2` | Jumlah proses worker `SO_REUSEPORT` |
| `DB_POOL_THREADS` | `4` | Jumlah thread pool DB (Postgres/MySQL) |
| `HTTP_IDLE_TIMEOUT` | `15` | Batas detik koneksi idle non-SSE sebelum ditutup |

## 5. Implikasi Keamanan & Performa

Penangan sinyal `SIGTERM`/`SIGINT` menutup seluruh koneksi aktif, melakukan `pthread_join` pada DB pool, menutup socket, dan membebaskan arena secara bersih (`exit 0`).

## 6. Kesalahan Umum

1. **Menghentikan server dengan `SIGKILL` (`kill -9`) alih-alih `SIGTERM`:** Mencegah `fwww_db_pool_shutdown()` dan `fwww_arena_free()` berjalan.
2. **Mengatur `WORKER_COUNT` jauh melebihi jumlah core CPU:** Sesuaikan `WORKER_COUNT` dengan jumlah core CPU untuk efisiensi cache terbaik.

## 7. Verifikasi

```bash
./fwww test
```

---
Sebelumnya: [Export CSV](../05-features-and-utilities/export-csv.md) | Berikutnya: [Memori dan I/O (`Arena` & `writev()`)](memory-and-io.md)
