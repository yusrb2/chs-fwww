Bahasa: [English](../../en/02-core-concepts/request-lifecycle.md) | **Bahasa Indonesia**

# Siklus Request

## 1. Tujuan

Membandingkan alur eksekusi request pada mode CGI klasik dengan runtime Linux `epoll` persisten (`./fwww_httpd` menggunakan `Arena Allocator` dan `writev()`).

## 2. Konsep Dasar

Handler di `features/` tidak pernah menyentuh socket secara langsung; seluruh input/output melewati `lib/fwww.chs` (`route_match`, `read_body`, `query_param`, dan output ke `stdout`). Pemisahan ini membuat binary `./app.cgi` yang sama dapat berjalan di CGI standar maupun di belakang `./fwww_httpd`.

```text
Mode CGI Klasik:
  Klien -> Web Server -> fork/exec(./app.cgi) -> stdout header+body -> Klien

Mode epoll Persisten (./fwww serve --fast -> ./fwww_httpd):
  Klien --(TCP_NODELAY)--> epoll_wait()
                              |
                              +--> Zero-Copy Parser (fwww_slice_t di c->rbuf)
                              +--> Cek Batas Header/Body (431 / 413 sebelum alokasi)
                              +--> Resolve X-Request-Id (sanitasi atau generate)
                              |
                              +--> GET /public/* ? --> Baca + ETag FNV-1a / 304 di C
                              +--> Route dinamis ? --> ./app.cgi (env FWWW_METRIC_*)
                              |
                              +--> Arena Allocator (header) + struct iovec[16]
                              +--> flush_or_arm_write() -> writev() scatter-gather
                              +--> fwww_arena_reset() O(1)
```

## 3. Contoh Implementasi

Menjalankan salah satu mode transport dari CLI:

```bash
# Dev server CGI Python standar di :8080
./fwww serve

# Server Linux epoll multi-worker persisten di :8080
./fwww serve --fast
```

Di `main.chs`, setiap request menginisialisasi session cookie dan memverifikasi koneksi DB sebelum masuk ke router:

```chant
_sid: call session_init()
db_ready: call connect_db()
if not [db_ready]:
    call render_error(500, "Missing or invalid DB_DRIVER / DB_TARGET in .env or environment")
else:
    do dispatch_http
```

## 4. Konfigurasi & Parameter

| Kunci `.env` | Default | Peran dalam Siklus |
| --- | --- | --- |
| `TRANSPORT_MODE` | `http` | Penanda mode runtime (`cgi` atau `http`) |
| `HTTP_PORT` | `8080` | Port TCP tempat `fwww_httpd` mendengarkan |
| `WORKER_COUNT` | `2` | Jumlah proses worker `SO_REUSEPORT` |
| `ARENA_BYTES` | `131072` | Kapasitas arena per worker (128 KB) |
| `UPLOAD_MAX_BYTES` | `1048576` | Batas maksimal body request (`413 Payload Too Large` jika lewat) |

## 5. Implikasi Keamanan & Performa

Pada mode `--fast`, aset `/public/*` dilayani langsung oleh C tanpa `fork()` sehingga menembus >10.000 req/s dengan `VmRSS` datar. Route dinamis tetap men-spawn `./app.cgi` (~13–15 ms) untuk isolasi memori antar-request.

## 6. Kesalahan Umum

1. **Mengira `./fwww serve` sudah memakai `epoll`:** `./fwww serve` memakai server dev Python; tambahkan `--fast` untuk mengompilasi dan menjalankan `./fwww_httpd`.
2. **Mengandalkan variabel global di `main.chs` lintas request:** Mode CGI bersifat *stateless*; simpan state persisten di database atau cookie bertanda tangan HMAC.

## 7. Verifikasi

```bash
./fwww test
./fwww bench
```

---
Sebelumnya: [Endpoint Pertama](../01-getting-started/first-endpoint.md) | Berikutnya: [Routing dan Context](routing-and-context.md)
