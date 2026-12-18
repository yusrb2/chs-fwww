Bahasa: [English](../../en/02-core-concepts/error-handling.md) | **Bahasa Indonesia**

# Penanganan Error

## 1. Tujuan

Menjelaskan bagaimana `render_error()` dan `APP_ENV` mencatat detail teknis ke log server sambil menyembunyikan informasi internal di lingkungan produksi.

## 2. Konsep Dasar

`render_error(status, technical_detail)` selalu mencatat `technical_detail` via `log_error("http_<status>", technical_detail)` ke `LOG_PATH` (lengkap dengan `req_id=<X-Request-Id>`), memilih template `views/errors/<status>.html` (`403`, `404`, `429`, `500`, atau fallback `views/message.html`), lalu memeriksa `is_production()`:
- Saat `APP_ENV=development`, `technical_detail` di-escape lalu ditampilkan di halaman error untuk mempermudah debugging.
- Saat `APP_ENV=production`, browser hanya menerima pesan netral dari `error_public_message(status)`.

## 3. Contoh Implementasi

```chant
if not (call csrf_verify([_csrf])):
    call render_error(403, "CSRF mismatch on POST /users")
    return
```

Untuk endpoint JSON API, kirimkan error JSON terstruktur:

```chant
call log_error("api", "Invalid user payload")
call render_json(400, "{\"ok\":false,\"error\":\"Invalid input\"}")
```

## 4. Konfigurasi & Parameter

| Status | Template Kustom | Ringkasan Pesan Publik |
| --- | --- | --- |
| `403` | `views/errors/403.html` | Akses ditolak / token CSRF tidak valid |
| `404` | `views/errors/404.html` | Halaman atau resource tidak ditemukan |
| `429` | `views/errors/429.html` | Batas rate limit terlampaui |
| `500` | `views/errors/500.html` | Terjadi kesalahan internal |
| `413` | Dikirim oleh `fwww_httpd` | `413 Payload Too Large` jika `Content-Length > UPLOAD_MAX_BYTES` |

## 5. Implikasi Keamanan & Performa

Pada mode `APP_ENV=production`, path database, driver, dan detail kegagalan internal hanya tertulis di `logs/app.log` dan tidak pernah bocor ke HTML response.

## 6. Kesalahan Umum

1. **Lupa mengganti `APP_ENV=production` di server publik:** Detail teknis internal akan tetap tampil di halaman error browser.
2. **Mencetak pesan error langsung dengan `show`:** Merusak struktur header CGI; selalu gunakan `render_error()` atau `render_json()`.

## 7. Verifikasi

```bash
APP_ENV=production DB_DRIVER=invalid ./app.cgi
grep "http_500" logs/app.log
```

---
Sebelumnya: [View dan Template](views-and-templates.md) | Berikutnya: [Ikhtisar Driver Database](../03-database/overview-drivers.md)
