Bahasa: [English](../../en/07-reference/troubleshooting.md) | **Bahasa Indonesia**

# Pemecahan Masalah

## 1. Tujuan

Mendiagnosis dan menyelesaikan kendala umum pada compiler, database, dan runtime di `chs-fwww`.

## 2. Konsep Dasar

Sebagian besar masalah berasal dari empat sumber: konfigurasi `.env` (`500` saat startup), header C dev belum terpasang saat `./fwww build`, pelanggaran aturan compiler Chant (`[E005]`, `[E006]`, `[E011]`), atau state lock/WAL SQLite.

## 3. Contoh Implementasi

Periksa log berdasarkan `X-Request-Id` dan uji koneksi database:

```bash
tail -n 30 logs/app.log
./fwww_db ping sqlite ./app.db
```

## 4. Konfigurasi & Parameter

| Gejala | Penyebab | Solusi |
| --- | --- | --- |
| `500 Internal Server Error` di semua route | `.env` belum ada atau `DB_DRIVER` salah | Salin `.env.example` ke `.env` lalu jalankan `./fwww migrate` |
| Error `gcc`: `sqlite3.h: No such file` | `libsqlite3-dev` belum terpasang | `sudo apt-get install -y libsqlite3-dev` |
| Error `gcc`: `libpq-fe.h` / `mysql.h` tidak ada | Header DB opsional belum terpasang | Pasang `libpq-dev` / `libmariadb-dev` atau pakai `--db=sqlite` |
| `[E005] Complexity Depth Limit Exceeded` | Indentasi > 3 tingkat | Gunakan *guard clause* `if ... return` atau ekstrak `task` |
| `[E011] Imperative Statement in Imported Module` | Ada `test` atau `mut` top-level di `lib/` / `core/` | Pindahkan blok `test` ke `tests/smoke_test.chs` atau `main.chs` |
| `403 Forbidden` saat `POST` | Token `_csrf` hilang atau tidak cocok | Pastikan `<input type="hidden" name="_csrf" value="{{csrf}}">` ada di form |

## 5. Implikasi Keamanan & Performa

Jangan mengakali `[E005]`, `[E006]`, atau `[E011]`; aturan tersebut menjaga kompleksitas tetap rendah, bebas injeksi shell, dan aman untuk konkurensi.

## 6. Kesalahan Umum

1. **Memakai binary `chant` versi lama di `~/.local/bin`:** Ekspor `CHANT_BIN` menuju binary `chant` terbaru (`>= 1.1.0`).
2. **Mencari detail error di browser saat `APP_ENV=production`:** Detail teknis hanya ditulis ke `logs/app.log` di mode produksi.

## 7. Verifikasi

```bash
./fwww test
```

---
Sebelumnya: [Referensi API Pustaka (`lib/` & `core/`)](api-lib-reference.md) | Berikutnya: [Glosarium](../glossary.md)
