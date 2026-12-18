Bahasa: [English](../../en/04-security-and-auth/rate-limiting.md) | **Bahasa Indonesia**

# Rate Limiting

## 1. Tujuan

Melindungi endpoint tulis dan autentikasi dari lonjakan brute-force menggunakan pembatas laju atomik di `lib/rate_limit.chs`.

## 2. Konsep Dasar

`rate_limit_check(bucket_key, max_requests, window_sec)` melacak jumlah request per `bucket_key` (misalnya `"users_create:[ip]"`) di tabel `_rate_limits`. `rate_hit()` mengeksekusi satu statement atomik `INSERT ... ON CONFLICT(bucket) DO UPDATE SET hits = CASE WHEN reset_at <= ? THEN 1 ELSE hits + 1 END ... RETURNING hits;` untuk mencegah *race condition* antar-proses paralel. Jika `hits > max_requests`, handler mencatat ke log dan merender `429 Too Many Requests` (`views/errors/429.html`).

## 3. Contoh Implementasi

```chant
ip: call client_ip()
if not (call rate_limit_check("users_create:[ip]", 0, 0)):
    return
```

Nilai `0, 0` otomatis membaca `RATE_LIMIT_MAX` (`20`) dan `RATE_LIMIT_WINDOW_SEC` (`60`) dari `.env`. Anda juga dapat memberi batas khusus per route, misalnya `rate_limit_check("login:[ip]", 5, 60)`.

## 4. Konfigurasi & Parameter

| Parameter / `.env` | Default | Keterangan |
| --- | --- | --- |
| `RATE_LIMIT_MAX` | `20` | Batas request maksimal per jendela waktu |
| `RATE_LIMIT_WINDOW_SEC` | `60` | Durasi jendela waktu dalam detik |
| `rate_limit_cleanup(now_epoch)` | `0` (`now`) | Menghapus baris kedaluwarsa (`reset_at <= now_epoch`) |

## 5. Implikasi Keamanan & Performa

Migrasi `migrations/002_perf_hardening.sql` menambahkan index `idx_rate_limits_reset_at` agar `./fwww cleanup` menghapus baris kedaluwarsa tanpa *full table scan*.

## 6. Kesalahan Umum

1. **Memakai `bucket_key` global tanpa IP atau user ID:** Selalu sertakan identitas klien (`"login:[ip]"`) agar satu klien tidak memblokir seluruh pengguna lain.
2. **Tidak menjadwalkan `./fwww cleanup`:** Jalankan `./fwww cleanup` secara berkala via cron atau systemd timer.

## 7. Verifikasi

```bash
chant test --sanitize tests/smoke_test.chs
./fwww cleanup
```

---
Sebelumnya: [API Bearer Token](api-bearer-tokens.md) | Berikutnya: [Keamanan File & Export CSV](safe-files-and-csv.md)
