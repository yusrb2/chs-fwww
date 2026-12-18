Bahasa: [English](../../en/04-security-and-auth/security-by-default.md) | **Bahasa Indonesia**

# Security by Default

## 1. Tujuan

Menjelaskan header keamanan HTTP otomatis, mekanisme CSRF + PRG, serta default `Cache-Control: no-store, private` pada `lib/fwww.chs`.

## 2. Konsep Dasar

Setiap response dari `redirect()`, `render_json()`, `write_cgi_response_with()`, dan `sse_begin()` memanggil `emit_security_headers()` yang mengirimkan:
- `X-Content-Type-Options: nosniff`
- `X-Frame-Options: DENY`
- `Referrer-Policy: strict-origin-when-cross-origin`
- `Content-Security-Policy: default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:`

Response dinamis juga otomatis menyertakan `Cache-Control: no-store, private` dan `X-Request-Id`.

## 3. Contoh Implementasi

```chant
body: call read_body()
_csrf: call input_text([body], "_csrf")
if not (call csrf_verify([_csrf])):
    call log_error("csrf", "Rejected request with invalid CSRF token")
    call render_error(403, "Invalid CSRF token")
    return
```

## 4. Konfigurasi & Parameter

| Kontrol Keamanan | Kunci `.env` | Default |
| --- | --- | --- |
| Secret HMAC | `APP_SECRET` | `change-this-to-a-long-random-hex-secret-in-production` |
| Masking detail error | `APP_ENV` | `development` (ubah ke `production` saat rilis) |
| Batas maksimal body | `UPLOAD_MAX_BYTES` | `1048576` (1 MB) |

## 5. Implikasi Keamanan & Performa

Penulisan header keamanan bersifat statis (nol alokasi tambahan). `CSP` memblokir eksekusi `<script>` inline sebagai lapisan pertahanan kedua.

## 6. Kesalahan Umum

1. **Melewatkan `csrf_verify()` pada handler `POST`:** Selalu validasi `_csrf` sebelum melakukan `INSERT`/`UPDATE`/`DELETE`.
2. **Memakai `APP_SECRET` bawaan di server publik:** Ganti dengan string acak 64 karakter hex.

## 7. Verifikasi

```bash
curl -i http://127.0.0.1:8080/users | grep -E "X-Frame-Options|Content-Security-Policy|Cache-Control"
```

---
Sebelumnya: [Threat Model](threat-model.md) | Berikutnya: [Session dan Role Guard](sessions-and-roles.md)
