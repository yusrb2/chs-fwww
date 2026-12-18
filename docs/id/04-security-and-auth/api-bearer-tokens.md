Bahasa: [English](../../en/04-security-and-auth/api-bearer-tokens.md) | **Bahasa Indonesia**

# API Bearer Token

## 1. Tujuan

Menyediakan autentikasi API *stateless* bertanda tangan HMAC (`lib/api_auth.chs`) tanpa menulis ke database maupun file sesi.

## 2. Konsep Dasar

`api_token_issue(subject, role, ttl_seconds)` meng-encode `subject|role|exp_epoch` menjadi `base64url` tanpa padding lalu menandatanganinya dengan `APP_SECRET` (`sess_sign`), menghasilkan `<payload_b64>.<sig_hex>`. `api_token_verify(token)` memeriksa format, membandingkan signature secara *constant-time* (`api_ct_equal`), men-decode klaim, dan memastikan `exp_epoch > now_epoch`.

## 3. Contoh Implementasi

```chant
import "./lib/api_auth.chs"

# Terbitkan token berumur 1 jam
tok: call api_token_issue("user-7", "admin", 3600)

# Lindungi endpoint API
payload: call require_bearer()
if [payload] is empty:
    return
claims: split [payload] by "|"
get [claims][0] -> [sub] or return
get [claims][1] -> [role] or return
call render_json(200, "{\"ok\":true,\"sub\":\"[sub]\",\"role\":\"[role]\"}")
```

## 4. Konfigurasi & Parameter

| Fungsi / `.env` | Signature / Default | Keterangan |
| --- | --- | --- |
| `API_TOKEN_TTL_SECONDS` | `86400` (24 jam) | Dipakai jika `ttl_seconds <= 0` pada `api_token_issue()` |
| `api_token_issue` | `(subject: TEXT, role: TEXT, ttl_seconds: NUMBER) -> TEXT` | Menerbitkan token `<b64>.<sig>` |
| `api_token_verify` | `(token: TEXT) -> TEXT` | Mengembalikan `"subject|role|exp"` atau `""` |
| `bearer_token_from_header` | `() -> TEXT` | Mengekstrak `Authorization: Bearer <token>` |
| `require_bearer` | `() -> TEXT` | Mengirim JSON `401` (`{"error":"Unauthorized"}`) jika gagal |

## 5. Implikasi Keamanan & Performa

Verifikasi token tidak menyentuh database maupun disk. Jangan menyimpan rahasia di `subject` atau `role` karena `base64url` dapat dibaca oleh pemegang token.

## 6. Kesalahan Umum

1. **Tidak langsung `return` saat `require_bearer()` mengembalikan `""`:** Handler tetap berjalan setelah `401` terkirim jika tidak dihentikan.
2. **Header `Authorization` terpotong oleh web server:** Pastikan Nginx/Apache meneruskan header `Authorization` ke CGI.

## 7. Verifikasi

```bash
chant test --sanitize tests/smoke_test.chs
```

---
Sebelumnya: [Session dan Role Guard](sessions-and-roles.md) | Berikutnya: [Rate Limiting](rate-limiting.md)
