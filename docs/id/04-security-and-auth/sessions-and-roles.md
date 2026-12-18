Bahasa: [English](../../en/04-security-and-auth/sessions-and-roles.md) | **Bahasa Indonesia**

# Session dan Role Guard

## 1. Tujuan

Menjelaskan cookie session bertanda tangan HMAC (`lib/session.chs`), hashing password PBKDF2-HMAC-SHA256, serta guard otorisasi berbasis role (`lib/auth.chs`).

## 2. Konsep Dasar

`session_id()` memvalidasi `Cookie: fwww_sid=<sid>.<sig>` menggunakan `APP_SECRET` (`sess_sign_with`). Pengunjung baru memperoleh `sid` deterministik per-proses dari `/proc/self/stat` `(pid, starttime)` sehingga `Set-Cookie`, `csrf_token()`, dan `flash_set()` konsisten dalam satu request tanpa `mut` global (`[E011]`).

Status login (`auth_login(user_id)`) dan role (`auth_set_role(role)`) disimpan di `logs/.auth_<sid>` dan `logs/.role_<sid>` (di luar `public/`), dan dihapus oleh `auth_logout()` atau `./fwww cleanup`.

## 3. Contoh Implementasi

```chant
# Verifikasi password dan mulai sesi admin
if not (call password_verify([plain_pw], [stored_hash])):
    call render_error(403, "Invalid credentials")
    return
_ok: call auth_login([uid])
_r: call auth_set_role("admin")
```

Melindungi route HTML dan JSON berdasarkan role:

```chant
# Guard route HTML (redirect /login jika tamu, 403 jika role tidak cocok)
if not (call require_role("admin")):
    return

# Guard route JSON API (balas 401 atau 403 JSON)
if not (call require_role_json("admin")):
    return
```

## 4. Konfigurasi & Parameter

| Fungsi (`lib/auth.chs`) | Signature | Perilaku |
| --- | --- | --- |
| `password_hash` | `(plain: TEXT) -> TEXT` | Salt acak 16-byte + 100.000 iterasi PBKDF2-HMAC-SHA256 |
| `password_verify` | `(plain: TEXT, hashed: TEXT) -> FLAG` | Validasi format dan hitung ulang digest PBKDF2 |
| `auth_login` / `auth_logout` | `(user_id: NUMBER) -> FLAG` / `()` | Menyimpan atau menghapus marker login sesi |
| `auth_set_role` / `auth_current_role` | `(role: TEXT) -> FLAG` / `-> TEXT` | Menyimpan atau membaca role sesi (default `"guest"`) |
| `has_role` | `(current_role: TEXT, required_role: TEXT) -> FLAG` | `[pure]` perbandingan case-insensitive setelah trim |
| `require_role` / `require_role_json` | `(required_role: TEXT) -> FLAG` | Cek login + role; kirim `403` jika gagal |

## 5. Implikasi Keamanan & Performa

PBKDF2 100.000 iterasi memperlambat serangan brute-force offline secara sengaja (~10–30 ms per proses hash/verifikasi via `openssl kdf`).

## 6. Kesalahan Umum

1. **Mengabaikan nilai balik `FLAG` dari `require_role()`:** Wajib langsung `return` saat bernilai `false`.
2. **Menaruh `logs/` di dalam `public/`:** Pertahankan `logs/` di luar `public/` agar `.auth_<sid>` tidak dapat diakses publik.

## 7. Verifikasi

```bash
chant test --sanitize main.chs
chant test --sanitize tests/smoke_test.chs
```

---
Sebelumnya: [Security by Default](security-by-default.md) | Berikutnya: [API Bearer Token](api-bearer-tokens.md)
