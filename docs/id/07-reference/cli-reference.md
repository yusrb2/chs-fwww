Bahasa: [English](../../en/07-reference/cli-reference.md) | **Bahasa Indonesia**

# Referensi CLI (`./fwww`)

## 1. Tujuan

Referensi lengkap seluruh perintah yang diimplementasikan di `cli.chs` (`./fwww`).

## 2. Konsep Dasar

Kompilasi `cli.chs` satu kali (`chant build cli.chs -o fwww`), lalu gunakan `./fwww <perintah>` untuk build, migrasi, *scaffolding*, pengujian, benchmark, dan pembersihan.

## 3. Contoh Implementasi

```bash
chant build cli.chs -o fwww
./fwww help
```

## 4. Konfigurasi & Parameter

| Perintah | Argumen / Flag | Keterangan |
| --- | --- | --- |
| `./fwww help` | `--help`, `-h` | Tampilkan ringkasan perintah |
| `./fwww build` | `[--db=sqlite\|postgres\|mysql] [--native]` | Build `./app.cgi`, `./fwww_db`, dan `./fwww_httpd` |
| `./fwww serve` | `[--fast] [--native]` | Jalankan server dev Python CGI atau `epoll` `./fwww_httpd` (`--fast`) |
| `./fwww watch` | — | Pantau file `.chs` dan rebuild `./app.cgi` otomatis |
| `./fwww test` | — | Jalankan suite integration test CGI + `epoll` (17 uji) |
| `./fwww bench` | `[--native]` | Uji 1.000 `/public/style.css` + 200 `/` keep-alive & cek `VmRSS` |
| `./fwww cleanup` | — | Hapus baris `_rate_limits` dan file sesi/flash kedaluwarsa |
| `./fwww migrate` | — | Terapkan file `migrations/*.sql` berstatus `PENDING` |
| `./fwww migrate:rollback` | — | Jalankan `<stem>.down.sql` untuk migrasi terakhir |
| `./fwww migrate:status` | — | Tampilkan tabel `APPLIED` / `PENDING` |
| `./fwww db:seed` | — | Jalankan `seeds/seed.sql` |
| `./fwww make:model` | `<table>` | Generate `models/<singular>.chs` dari `schema.sql` |
| `./fwww make:feature` | `<domain>` atau `--from-schema <table>` | Buat kerangka handler & view |
| `./fwww make:view` | `<domain/name>` | Buat `views/<domain>/<name>.html` |
| `./fwww make:core` | `<name>` | Buat modul `[pure]` `core/<name>.chs` + file uji |
| `./fwww route:list` | — | Parse `main.chs` dan tampilkan daftar route |

## 5. Implikasi Keamanan & Performa

Seluruh perintah *scaffolding* memvalidasi nama dengan `cli_is_safe_ident()` / `cli_is_safe_table()` (`[a-z0-9_]`) untuk mencegah *path traversal*.

## 6. Kesalahan Umum

1. **Menjalankan `./fwww test` tanpa `libsqlite3-dev` atau `python3`:** Keduanya dibutuhkan oleh `./fwww_httpd` dan test runner.
2. **Lupa rebuild `./fwww` setelah mengubah `cli.chs`:** Jalankan `chant build cli.chs -o fwww`.

## 7. Verifikasi

```bash
./fwww help
./fwww route:list
```

---
Sebelumnya: [Backup dan Recovery](../06-performance-and-ops/backup-and-recovery.md) | Berikutnya: [Referensi Environment (`.env`)](env-reference.md)
