Bahasa: [English](../../en/03-database/transactions-and-wal.md) | **Bahasa Indonesia**

# Transaksi dan WAL

## 1. Tujuan

Menjelaskan transaksi multi-statement atomik (`db_exec_tx`) dan konfigurasi konkurensi SQLite Write-Ahead Logging (`WAL`).

## 2. Konsep Dasar

Pada mode CGI, setiap pemanggilan `db_exec()` membuka dan menutup koneksi baru lewat `./fwww_db` (atau CLI). Karena itu, memanggil `db_begin()` lalu `db_exec()` secara terpisah di CGI tidak berbagi koneksi yang sama. Solusinya adalah `db_exec_tx(statements: LIST<TEXT>)`, yang membungkus seluruh statement dalam satu batch `BEGIN IMMEDIATE; ... COMMIT;` (atau `START TRANSACTION; ... COMMIT;` di MySQL) pada satu koneksi.

Untuk konkurensi SQLite, `fwww_sqlite.c` mengaktifkan `PRAGMA journal_mode = WAL;`, `PRAGMA synchronous = NORMAL;`, `PRAGMA foreign_keys = ON;`, dan `sqlite3_busy_timeout(g_db, 5000)` agar pembaca tidak terblokir penulis dan tulis paralel menunggu hingga 5 detik sebelum mengembalikan `SQLITE_BUSY`.

## 3. Contoh Implementasi

```chant
stmts: [
    "INSERT INTO users (name, email) VALUES ('Alice', 'alice@example.com');",
    "INSERT INTO users (name, email) VALUES ('Bob', 'bob@example.com');"
]
if not (call db_exec_tx([stmts])):
    call render_error(500, "Atomic batch transaction failed")
    return
```

## 4. Konfigurasi & Parameter

| Helper / Pragma | Efek |
| --- | --- |
| `db_exec_tx(statements)` | Batch atomik `BEGIN IMMEDIATE ... COMMIT` dalam satu koneksi |
| `db_begin()`, `db_commit()`, `db_rollback()` | Primitif dasar untuk sesi koneksi persisten |
| `PRAGMA journal_mode = WAL;` | Pembaca paralel tanpa mengunci penulis |
| `busy_timeout = 5000` | Menunggu lock SQLite hingga 5.000 ms |

## 5. Implikasi Keamanan & Performa

`WAL` + `synchronous = NORMAL` meningkatkan throughput tulis SQLite di lingkungan multi-worker `./fwww_httpd` tanpa mengorbankan konsistensi data.

## 6. Kesalahan Umum

1. **Memakai `db_begin()` lalu `db_exec()` terpisah di CGI:** Gunakan `db_exec_tx([stmts])` agar dieksekusi dalam satu koneksi.
2. **Menyalin `app.db` secara langsung tanpa `app.db-wal` saat server aktif:** Gunakan `sqlite3 app.db ".backup ..."` (lihat [Backup dan Recovery](../06-performance-and-ops/backup-and-recovery.md)).

## 7. Verifikasi

```bash
sqlite3 app.db "PRAGMA journal_mode;"
```

---
Sebelumnya: [Query dan Codegen Micro-ORM](queries-and-models.md) | Berikutnya: [Threat Model](../04-security-and-auth/threat-model.md)
