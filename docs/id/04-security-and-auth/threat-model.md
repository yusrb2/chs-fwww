Bahasa: [English](../../en/04-security-and-auth/threat-model.md) | **Bahasa Indonesia**

# Threat Model

## 1. Tujuan

Memetakan kelas ancaman web dan sistem yang dimitigasi oleh `chs-fwww` serta hubungan antara invarian compiler (`[E002]`, `[E006]`) dan pertahanan runtime.

## 2. Konsep Dasar

Seluruh input eksternal (`route_param`, `query_param`, `input_text`, `env`, pembacaan file) ditandai `[TAINTED]` oleh compiler `chant`. Compiler menolak interpolasi data `[TAINTED]` ke perintah shell (`[E006]`), memaksa seluruh pemanggilan subprocess (`sqlite3`, `openssl`, `sendmail`, `./fwww_db`) memakai array argumen eksplisit lewat `execve()`.

## 3. Contoh Implementasi

| Ancaman | Pertahanan di `chs-fwww` | Lokasi Implementasi |
| --- | --- | --- |
| Command Injection | Taint tracking `[E006]` + `exec [...]` bebas `/bin/sh` | Compiler `chant` + `lib/` |
| SQL Injection | Binding `?` lewat `db_query_params` / `db_exec_params` | `lib/fwww.chs`, `runtime/fwww_*.c` |
| XSS (Stored/Reflected) | `html_escape()`, auto-escape `render_page()`, `CSP` ketat | `lib/fwww.chs` |
| CSRF | `csrf_token()` per sesi + `csrf_verify()` + `SameSite=Lax` | `lib/session.chs` |
| CRLF Header / Log Injection | `sanitize_header_value()`, `log_clean_field()`, `mail_has_header_ctl()` | `lib/fwww.chs`, `lib/log.chs`, `lib/mail.chs` |
| Path Traversal | Validasi ketat penolak `..`/`/`/`\` di `upload`, `i18n`, `export`, `fwww_net.c` | `lib/`, `runtime/fwww_net.c` |
| DoS / Slowloris / OOM | Batas `CONTENT_LENGTH` (`413`), batas header (`431`), idle timeout | `lib/fwww.chs`, `runtime/fwww_net.c` |
| CSV Formula Injection | Awalan `'` untuk sel `=`, `+`, `-`, `@`, `\t`, `\r` | `lib/export.chs` |

## 4. Konfigurasi & Parameter

Periksa aliran *taint* dan invarian keamanan kapan saja:

```bash
chant check --strict main.chs
chant check --audit main.chs
```

## 5. Implikasi Keamanan & Performa

Seluruh mitigasi berjalan langsung dalam kode C terkompilasi tanpa middleware eksternal, menjaga konsumsi RAM tetap rendah.

## 6. Kesalahan Umum

1. **Mengandalkan `CSP` saja tanpa `html_escape()`:** Tetap wajib escape nilai dinamis sebelum masuk ke HTML.
2. **Mengarahkan web server root ke folder proyek alih-alih `public/`:** Membuat `.env` dan `app.db` dapat diakses publik.

## 7. Verifikasi

```bash
./fwww test
```

---
Sebelumnya: [Transaksi dan WAL](../03-database/transactions-and-wal.md) | Berikutnya: [Security by Default](security-by-default.md)
