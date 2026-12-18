Bahasa: [English](../../en/05-features-and-utilities/caching-etag.md) | **Bahasa Indonesia**

# HTTP Caching (`ETag`)

## 1. Tujuan

Menghemat bandwidth dan CPU untuk aset statis maupun endpoint publik menggunakan `ETag`, `304 Not Modified`, dan header `Cache-Control`.

## 2. Konsep Dasar

`chs-fwww` memisahkan response dinamis privat (`Cache-Control: no-store, private`) dari response publik yang boleh di-cache:
- Aset `/public/*` di `fwww_httpd` menghitung `ETag` FNV-1a 64-bit di C dan membalas `304 Not Modified` tanpa body ketika `If-None-Match` cocok.
- Endpoint Chant publik memakai `render_json_cached()` atau `render_cached_page()` yang menghitung `etag_hash(body)` secara murni dan memanggil `write_cgi_not_modified()` saat `etag_matches()` bernilai `true`.

## 3. Contoh Implementasi

```chant
call render_json_cached(200, "{\"status\":\"public\"}", "public, max-age=30")
```

```chant
call render_cached_page(200, "views/message.html", "Tentang", "msg", "Halaman publik", "public, max-age=60")
```

## 4. Konfigurasi & Parameter

| Helper (`lib/fwww.chs`) | Signature | Perilaku |
| --- | --- | --- |
| `etag_hash` | `(body: TEXT) -> TEXT` | `[pure]` ETag terkuota deterministik `"<h1>-<h2>"` |
| `cache_control` | `(policy: TEXT) -> TEXT` | `[pure]` header `Cache-Control: ...` tersanitasi |
| `etag_matches` | `(etag: TEXT) -> FLAG` | Memeriksa `HTTP_IF_NONE_MATCH` (termasuk `W/` dan `*`) |
| `render_json_cached` | `(status, json_body, cc_policy)` | Mengirim `304` jika cocok atau `200` dengan `ETag` |
| `render_cached_page` | `(status, view_path, title, key, value, cc_policy)` | Halaman HTML publik (slot `{{csrf}}` & `{{flash}}` dikosongkan) |

## 5. Implikasi Keamanan & Performa

`render_cached_page()` sengaja mengosongkan `{{csrf}}` dan `{{flash}}` agar token pribadi pengguna tidak pernah tersimpan di cache perantara.

## 6. Kesalahan Umum

1. **Memakai `render_cached_page()` pada halaman ber-form atau ber-sesi:** Gunakan `render_page()` (`no-store, private`) untuk halaman privat.
2. **Mengharapkan body pada response `304`:** `fwww_net.c` memaksa `cgi_blen = 0` untuk status `304` sesuai standar HTTP/1.1.

## 7. Verifikasi

```bash
./fwww test
```

---
Sebelumnya: [Server-Sent Events (`SSE`)](sse-realtime.md) | Berikutnya: [Export CSV](export-csv.md)
