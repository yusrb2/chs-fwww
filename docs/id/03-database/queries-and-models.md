Bahasa: [English](../../en/03-database/queries-and-models.md) | **Bahasa Indonesia**

# Query dan Codegen Micro-ORM

## 1. Tujuan

Menjelaskan eksekusi SQL parameterized (`db_query_params`, `db_exec_params`), pembacaan record `\x1f`/`\x1e`, serta generasi Codegen Micro-ORM melalui `./fwww make:model`.

## 2. Konsep Dasar

Alih-alih ORM runtime berbasis *reflection*, `./fwww make:model <table>` mem-parsing `CREATE TABLE <table> (...)` di `schema.sql` dan menghasilkan fungsi CRUD statis di `models/<singular>.chs`. Setiap fungsi tetap menampilkan SQL secara transparan dengan placeholder `?`.

Baris hasil `db_query_params()` dipisahkan dengan karakter kontrol ASCII `\x1e` (baris) dan `\x1f` (kolom via `split_fields()`), sehingga koma, pipe, atau newline di dalam input user tidak pernah merusak kolom.

## 3. Contoh Implementasi

Menghasilkan model dari `schema.sql`:

```bash
./fwww make:model users
```

Memanggil model di `features/`:

```chant
rows: call user_paginate(20, 0)
each rec in [rows]:
    fields: call split_fields([rec])
    get [fields][0] -> [id] or skip
    get [fields][1] -> [name] or skip

ok: call user_create([name], [email])
```

Query parameterized langsung tanpa wrapper model:

```chant
found: call db_query_params("SELECT id, name FROM users WHERE email = ?;", [[email]])
```

## 4. Konfigurasi & Parameter

| Primitif (`lib/fwww.chs`) | Signature | Nilai Balik |
| --- | --- | --- |
| `db_query_params` | `(sql: TEXT, params: LIST<TEXT>)` | `LIST<TEXT>` (tiap elemen berisi 1 baris berpemisah `\x1f`) |
| `db_query` | `(sql: TEXT)` | `LIST<TEXT>` (SELECT tanpa parameter) |
| `split_fields` | `(record: TEXT)` | `LIST<TEXT>` (daftar kolom sesuai urutan SELECT) |
| `db_exec_params` | `(sql: TEXT, params: LIST<TEXT>)` | `FLAG` (`true` jika berhasil) |
| `db_exec` | `(sql: TEXT)` | `FLAG` (perintah tulis tanpa parameter) |

## 5. Implikasi Keamanan & Performa

Nilai parameter dikirim shell-free melalui `execve()` ke `./fwww_db` dan di-bind sebagai parameter terpisah, sehingga kebal terhadap SQL injection. Driver SQLite juga menyimpan cache hingga 16 *prepared statement*.

## 6. Kesalahan Umum

1. **Menginterpolasi variabel ke string SQL:** Jangan menulis `"SELECT * FROM users WHERE id = [id]"`; gunakan `?` dan kirimkan `[id]` di `params`.
2. **Memecah hasil query dengan `split [rec] by ","`:** Selalu gunakan `split_fields([rec])`.

## 7. Verifikasi

```bash
./fwww test
```

---
Sebelumnya: [Migrasi dan Seed](migrations-and-seeds.md) | Berikutnya: [Transaksi dan WAL](transactions-and-wal.md)
