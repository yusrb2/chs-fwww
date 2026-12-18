Bahasa: [English](../../en/02-core-concepts/routing-and-context.md) | **Bahasa Indonesia**

# Routing dan Context

## 1. Tujuan

Menjelaskan bagaimana `chs-fwww` menormalisasi URI, mencocokkan route statis maupun dinamis (`:param`), serta membaca data form, query string, dan IP klien.

## 2. Konsep Dasar

`route()` membaca `REQUEST_METHOD` dan `PATH_INFO` (atau `REQUEST_URI` melalui `resolve_uri_route()`), membuang query string dan slash penutup (`normalize_path()`), lalu membentuk string `"METHOD /path"` (misalnya `"GET /users/42"`). `route_match("GET /users/:id")` memeriksa jumlah segmen dan menganggap segmen berawalan `:` sebagai wildcard non-kosong yang dapat diambil lewat `route_param("GET /users/:id", "id")`.

## 3. Contoh Implementasi

```chant
# Pencocokan route dinamis dan ekstraksi parameter
if call route_match("GET /users/:id"):
    raw_id: call route_param("GET /users/:id", "id")
    page: call query_param("page")
    ip: call client_ip()
```

Membaca form body `application/x-www-form-urlencoded` secara aman:

```chant
body: call read_body()
name: call input_text([body], "name")
email: call input_text([body], "email")
```

## 4. Konfigurasi & Parameter

| Helper | Sumber | Keterangan |
| --- | --- | --- |
| `route()` | `REQUEST_METHOD`, `PATH_INFO` / `REQUEST_URI` | String ternormalisasi `"METHOD /path"` |
| `route_match(pattern)` | Route aktif | Pencocokan statis atau segmen `:param` |
| `route_param(pattern, name)` | Route aktif | Mengambil nilai `:name` atau `""` |
| `query_param(key)` | `QUERY_STRING` | Parameter query yang sudah di-URL-decode |
| `read_body()` | `/dev/stdin` + `CONTENT_LENGTH` | Membaca body dengan batas `UPLOAD_MAX_BYTES` |
| `input_text(body, key)` | String dari `read_body()` | Field form yang sudah di-URL-decode |
| `client_ip()` | `REMOTE_ADDR` | IP tersanitasi (default `"127.0.0.1"`) |

## 5. Implikasi Keamanan & Performa

`read_body()` memvalidasi `CONTENT_LENGTH` terhadap `max_body_bytes()` (`UPLOAD_MAX_BYTES`, default 1 MB) sebelum membaca `/dev/stdin` guna mencegah OOM dan hang. `client_ip()` membersihkan `\r` dan `\n` lewat `sanitize_header_value()`.

## 6. Kesalahan Umum

1. **Memanggil `read_body()` dua kali dalam satu request:** `/dev/stdin` hanya bisa dibaca satu kali; simpan ke variabel `body` lalu teruskan ke `input_text([body], key)`.
2. **Menulis `route_match("/users")` tanpa method HTTP:** Selalu sertakan method (`"GET /users"`, `"POST /users"`).

## 7. Verifikasi

```bash
./fwww route:list
curl -i "http://127.0.0.1:8080/users?page=1"
```

---
Sebelumnya: [Siklus Request](request-lifecycle.md) | Berikutnya: [Validasi Murni (`[pure]`)](validation-pure.md)
