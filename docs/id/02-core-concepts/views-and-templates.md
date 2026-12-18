Bahasa: [English](../../en/02-core-concepts/views-and-templates.md) | **Bahasa Indonesia**

# View dan Template

## 1. Tujuan

Menjelaskan cara `chs-fwww` merender halaman HTML dengan aman menggunakan `views/layout.html`, template parsial, `html_escape()`, serta injeksi otomatis flash dan token CSRF.

## 2. Konsep Dasar

Template berupa file `.html` standar dengan penanda `{{placeholder}}`. `render_page()` otomatis melakukan `html_escape()` pada `title` dan `value`, menyisipkan banner flash satu kali (`{{flash}}`) serta token CSRF (`{{csrf}}`) melalui `session_render_bundle()`, lalu membungkusnya dengan `views/layout.html`. Untuk fragmen HTML yang dirakit manual (misalnya baris tabel `views/users/row.html`), escape setiap kolom lalu panggil `render_page_html()` atau `render_page_vars()`.

## 3. Contoh Implementasi

```chant
# View dengan satu slot yang otomatis di-escape
call render_page(200, "views/message.html", "Info", "msg", [raw_message])
```

Merender daftar baris dengan memuat template satu kali sebelum loop:

```chant
row_tpl: call load_view("views/users/row.html")
mut table_rows: ""
each rec in [records]:
    fields: call split_fields([rec])
    get [fields][0] -> [raw_id] or skip
    safe_id: call html_escape([raw_id])
    row: call tpl_replace([row_tpl], "id", [safe_id])
    table_rows = "[table_rows][row]"
call render_page_vars(200, "views/users/list.html", "Users", "rows", [table_rows], "nav", [nav_html])
```

## 4. Konfigurasi & Parameter

| Fungsi (`lib/fwww.chs`) | Auto-Escape Isi? | Bungkus Layout + CSRF + Flash? |
| --- | --- | --- |
| `render_view(status, view_path, key, value)` | Ya (`value`) | Tidak (view mandiri + `{{csrf}}`) |
| `render_page(status, view_path, title, key, value)` | Ya (`title`, `value`) | Ya |
| `render_page_html(status, view_path, title, key, trusted_html)` | Hanya `title` | Ya |
| `render_page_vars(status, view_path, title, k1, v1, k2, v2)` | Hanya `title` | Ya |

## 5. Implikasi Keamanan & Performa

Seluruh response HTML dinamis mengirim `Cache-Control: no-store, private` dan header keamanan lengkap (`CSP`, `X-Frame-Options: DENY`, `nosniff`). Memuat `row_tpl` sebelum loop mencegah pembacaan disk berulang per baris.

## 6. Kesalahan Umum

1. **Memanggil `load_view()` di dalam loop `each rec in [records]`:** Menimbulkan I/O disk berulang di setiap baris.
2. **Mengirim kolom DB mentah ke `render_page_html()`:** Membuka celah stored XSS; selalu panggil `html_escape()` untuk setiap kolom terlebih dahulu.

## 7. Verifikasi

```bash
./fwww test
```

---
Sebelumnya: [Validasi Murni (`[pure]`)](validation-pure.md) | Berikutnya: [Penanganan Error](error-handling.md)
