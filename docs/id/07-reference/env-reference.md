Bahasa: [English](../../en/07-reference/env-reference.md) | **Bahasa Indonesia**

# Referensi Environment (`.env`)

## 1. Tujuan

Mendokumentasikan seluruh variabel konfigurasi pada `.env.example`, `lib/`, dan `runtime/`.

## 2. Konsep Dasar

`read_env_config(key, fallback)` membaca environment variabel proses OS terlebih dahulu, lalu `./.env` jika kosong. Variabel proses selalu mengalahkan nilai di `.env`.

## 3. Contoh Implementasi

```bash
cp .env.example .env
APP_ENV=production HTTP_PORT=9090 ./fwww_httpd
```

## 4. Konfigurasi & Parameter

| Variabel | Default | Dipakai Oleh |
| --- | --- | --- |
| `APP_ENV` | `development` | `lib/fwww.chs` (`development` \| `production`) |
| `TRANSPORT_MODE` | `http` | `.env.example` (`cgi` \| `http`) |
| `HTTP_PORT` | `8080` | `runtime/fwww_net.c`, `cli.chs` |
| `WORKER_COUNT` | `2` | `runtime/fwww_net.c`, `cli.chs` |
| `ARENA_BYTES` | `131072` | `runtime/fwww_net.c` (kapasitas arena per worker) |
| `HTTP_IDLE_TIMEOUT` | `15` | `runtime/fwww_net.c` (detik) |
| `DB_POOL_THREADS` | `4` | `runtime/fwww_net.c` (pool `postgres`/`mysql`) |
| `DB_DRIVER` | `sqlite` | `lib/fwww.chs` (`sqlite` \| `postgres` \| `mysql`) |
| `DB_TARGET` | `./app.db` | `lib/fwww.chs` (path SQLite atau DSN fallback) |
| `DB_HOST` | `127.0.0.1` | `lib/fwww.chs` (`postgres`/`mysql`) |
| `DB_PORT` | `5432` | `lib/fwww.chs` (`5432` pg / `3306` mysql) |
| `DB_NAME` | `app` | `lib/fwww.chs` |
| `DB_USER` / `DB_PASS` | kosong | `lib/fwww.chs` |
| `APP_SECRET` | `change-this-...` | `lib/session.chs`, `lib/api_auth.chs` |
| `LOG_PATH` | `./logs/app.log` | `lib/log.chs` |
| `RATE_LIMIT_MAX` | `20` | `lib/rate_limit.chs` |
| `RATE_LIMIT_WINDOW_SEC` | `60` | `lib/rate_limit.chs` |
| `UPLOAD_MAX_BYTES` | `1048576` | `lib/fwww.chs`, `runtime/fwww_net.c` |
| `UPLOAD_DIR` | `./uploads` | `lib/upload.chs` |
| `APP_LOCALE` | `en` | `lib/i18n.chs` |
| `MAIL_MODE` | `log` | `lib/mail.chs` (`log` \| `sendmail`) |
| `MAIL_FROM` | `noreply@example.local` | `lib/mail.chs` |
| `MAIL_LOG_PATH` | `./logs/mail.log` | `lib/mail.chs` |
| `API_TOKEN_TTL_SECONDS` | `86400` | `lib/api_auth.chs` |

## 5. Implikasi Keamanan & Performa

Simpan `.env` di luar `public/` dengan izin ketat (`chmod 600 .env`).

## 6. Kesalahan Umum

1. **Membungkus nilai `.env` dengan tanda kutip (`APP_ENV="production"`):** Parser membaca tanda kutip secara harfiah; tulis `APP_ENV=production`.
2. **Mengosongkan `DB_DRIVER`:** Otomatis jatuh ke `sqlite`.

## 7. Verifikasi

```bash
./fwww test
```

---
Sebelumnya: [Referensi CLI (`./fwww`)](cli-reference.md) | Berikutnya: [Referensi API Pustaka (`lib/` & `core/`)](api-lib-reference.md)
