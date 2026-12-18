Bahasa: [English](../../en/01-getting-started/first-endpoint.md) | **Bahasa Indonesia**

# Endpoint Pertama

## 1. Tujuan

Menunjukkan cara menambahkan endpoint HTTP statis maupun dinamis (`:id`) menggunakan `route_match()`, `route_param()`, validasi murni, serta output JSON/HTML.

## 2. Konsep Dasar

`dispatch_http()` di `main.chs` mengevaluasi `route_match("METHOD /path")` secara berurutan dari atas ke bawah. Route yang cocok memanggil `task` di `features/` dengan pola 5 langkah linier: `Input -> Validasi -> Parameter -> SQL -> Render`, memakai *guard clause* `return` awal agar kedalaman indentasi tetap di bawah batas `[E005]` (maksimal 3).

## 3. Contoh Implementasi

Buat modul handler `features/ping/show.chs`:

```chant
import "../../lib/fwww.chs"
import "../../core/validate.chs"

# Handle GET /ping/:name with pure validation and JSON output.
# @return void
task ping_show():
    raw_name: call route_param("GET /ping/:name", "name")
    if not (call validate_min_len([raw_name], 2)):
        call render_json(400, "{\"ok\":false,\"error\":\"Name must be at least 2 characters\"}")
        return
    safe_name: call html_escape([raw_name])
    call render_json(200, "{\"ok\":true,\"name\":\"[safe_name]\"}")
```

Daftarkan di `dispatch_http()` pada `main.chs`:

```chant
    if call route_match("GET /ping/:name"):
        do ping_show
        return
```

Atau buat kerangka CRUD lengkap otomatis dari `schema.sql`:

```bash
./fwww make:feature --from-schema products
```

## 4. Konfigurasi & Parameter

| Helper | Signature | Nilai Balik |
| --- | --- | --- |
| `route_match` | `route_match(pattern: TEXT)` | `FLAG` (`true` jika method & segmen cocok) |
| `route_param` | `route_param(pattern: TEXT, name: TEXT)` | `TEXT` (nilai segmen `:name` atau `""`) |
| `render_json` | `render_json(status: NUMBER, json_body: TEXT)` | `void` (lengkap dengan security headers & `X-Request-Id`) |

## 5. Implikasi Keamanan & Performa

Nilai dari `route_param()` berasal dari URI klien dan berstatus `[TAINTED]`. Validasi lewat `core/`, ikat ke SQL dengan `?`, dan escape dengan `html_escape()` atau `json_escape_str()` sebelum dikirim ke klien.

## 6. Kesalahan Umum

1. **Lupa menulis `return` setelah `do ...` di `dispatch_http()`:** Alur akan berlanjut ke `render_error(404, ...)` di akhir `dispatch_http()`.
2. **Blok `if ... else` bersarang terlalu dalam:** Memicu error compiler `[E005]`; gunakan *guard clause* `if ... return`.

## 7. Verifikasi

```bash
chant check --strict main.chs
./fwww route:list
./fwww test
```

---
Sebelumnya: [Struktur Proyek](project-structure.md) | Berikutnya: [Siklus Request](../02-core-concepts/request-lifecycle.md)
