Bahasa: [English](../../en/05-features-and-utilities/mail.md) | **Bahasa Indonesia**

# Mailer (`lib/mail.chs`)

## 1. Tujuan

Mengirim notifikasi email secara aman di mode development (`MAIL_MODE=log`) maupun produksi (`MAIL_MODE=sendmail`) melalui `lib/mail.chs`.

## 2. Konsep Dasar

`mail_send(recipient, subject, body)` menjalankan dua pemeriksaan awal: `mail_has_header_ctl()` menolak `\r`, `\n`, dan `\x00` pada `recipient` dan `subject` (mencegah *email header injection*), lalu `validate_email()` memvalidasi format alamat. Pada `MAIL_MODE=log`, pesan dicatat ke `MAIL_LOG_PATH` (`./logs/mail.log`) lengkap dengan timestamp dan `req_id`. Pada `MAIL_MODE=sendmail`, binary `sendmail` dipanggil bebas `/bin/sh` lewat `execve()`.

## 3. Contoh Implementasi

```chant
import "./lib/mail.chs"

sent: call mail_send("budi@example.com", "Akun Dibuat", "Selamat datang di chs-fwww.")
if not [sent]:
    call log_error("users_create", "Notification delivery failed")
```

## 4. Konfigurasi & Parameter

| Kunci `.env` | Default | Keterangan |
| --- | --- | --- |
| `MAIL_MODE` | `log` | `log` (tulis ke file) atau `sendmail` (eksekusi `sendmail`) |
| `MAIL_FROM` | `noreply@example.local` | Alamat pengirim |
| `MAIL_LOG_PATH` | `./logs/mail.log` | Lokasi file log saat `MAIL_MODE=log` |

## 5. Implikasi Keamanan & Performa

Penolakan CR/LF/NUL mencegah penyisipan header `Bcc:` oleh penyerang. Pemanggilan tanpa shell menjaga kepatuhan `[E006]`.

## 6. Kesalahan Umum

1. **Mengaktifkan `MAIL_MODE=sendmail` tanpa MTA terpasang:** Pengiriman akan gagal dan dicatat via `log_error("mail", ...)`; gunakan `MAIL_MODE=log` di lokal.
2. **Mengisi `subject` dengan teks multi-baris:** `mail_send()` menolak `subject` yang mengandung `\r` atau `\n` dan mengembalikan `false`.

## 7. Verifikasi

```bash
chant test --sanitize tests/smoke_test.chs
```

---
Sebelumnya: [Internationalization (`i18n`)](i18n.md) | Berikutnya: [Server-Sent Events (`SSE`)](sse-realtime.md)
