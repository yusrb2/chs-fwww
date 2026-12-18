Bahasa: [English](../../en/05-features-and-utilities/export-csv.md) | **Bahasa Indonesia**

# Export CSV

## 1. Tujuan

Menghasilkan unduhan CSV sesuai standar RFC 4180 secara aman dengan `lib/export.chs` sambil memblokir *CSV Formula Injection* dan *path traversal* pada `Content-Disposition`.

## 2. Konsep Dasar

`csv_escape_cell(value)` memeriksa apakah `value` diawali `=`, `+`, `-`, `@`, `\t`, atau `\r`; jika ya, sel diawali `'`. Selanjutnya, jika sel mengandung `,`, `"`, `\r`, atau `\n`, tanda kutip ganda digandakan dan sel dibungkus `"..."`. `csv_row(cells)` menggabungkan sel dengan `,` dan mengakhiri baris dengan `\r\n`. `send_csv(filename, csv_body)` memvalidasi `filename` lewat `csv_is_safe_filename()` (fallback `"export.csv"` bila tidak aman) lalu mengirim header unduhan.

## 3. Contoh Implementasi

```chant
import "./lib/export.chs"

task users_export_csv():
    mut csv: call csv_row(["id", "name", "email"])
    rows: call user_all()
    each rec in [rows]:
        fields: call split_fields([rec])
        get [fields][0] -> [id] or skip
        get [fields][1] -> [name] or skip
        get [fields][2] -> [email] or skip
        line: call csv_row([[id], [name], [email]])
        csv = "[csv][line]"
    call send_csv("users.csv", [csv])
```

## 4. Konfigurasi & Parameter

| Fungsi (`lib/export.chs`) | Signature | Kemurnian / Header |
| --- | --- | --- |
| `csv_escape_cell` | `(value: TEXT) -> TEXT` | `[pure]` |
| `csv_row` | `(cells: LIST<TEXT>) -> TEXT` | `[pure]` |
| `csv_is_safe_filename` | `(filename: TEXT) -> FLAG` | `[pure]` |
| `send_csv` | `(filename: TEXT, csv_body: TEXT) -> void` | Mengirim `Content-Type: text/csv; charset=utf-8`, `Content-Disposition`, `nosniff`, `no-store`, `X-Request-Id` |

## 5. Implikasi Keamanan & Performa

Awalan `'` melumpuhkan payload `=CMD|' /C calc'!A0` di Excel maupun LibreOffice Calc. `X-Content-Type-Options: nosniff` mencegah MIME sniffing di browser.

## 6. Kesalahan Umum

1. **Menulis `\n` manual alih-alih `\r\n`:** Gunakan `csv_row()` agar sesuai RFC 4180.
2. **Melewatkan `csv_escape_cell()` pada kolom teks:** Penyerang bisa mengisi `+1+1` atau `-2+3` pada kolom nama.

## 7. Verifikasi

```bash
chant test --sanitize tests/smoke_test.chs
```

---
Sebelumnya: [HTTP Caching (`ETag`)](caching-etag.md) | Berikutnya: [Arsitektur Mode Cepat](../06-performance-and-ops/architecture-fast.md)
