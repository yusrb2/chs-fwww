Bahasa: [English](../../en/04-security-and-auth/safe-files-and-csv.md) | **Bahasa Indonesia**

# Keamanan File & Export CSV

## 1. Tujuan

Mencegah *path traversal*, eksekusi file berbahaya, dan *CSV Formula Injection* menggunakan `lib/upload.chs` serta `lib/export.chs`.

## 2. Konsep Dasar

Nama file dan sel spreadsheet dari user adalah input tidak tepercaya:
- `upload_save_safe(raw_filename, content, allowed_exts, max_bytes)` menolak `..`, `/`, `\`, memeriksa ekstensi terhadap *whitelist* CSV eksplisit, menegakkan `max_bytes` (termasuk ukuran aktual di disk via `stat -c %s`), lalu menyimpan sebagai `<32-hex>.<ext>` di `UPLOAD_DIR` (`./uploads`) di luar `public/`.
- `csv_escape_cell()` memberi awalan `'` untuk sel yang diawali `=`, `+`, `-`, `@`, `\t`, `\r` serta membungkus sel yang mengandung `,`, `"`, `\r`, atau `\n` sesuai RFC 4180. `send_csv()` memvalidasi nama file dengan `csv_is_safe_filename()`.

## 3. Contoh Implementasi

```chant
saved: call upload_save_safe([raw_name], [raw_bytes], "txt,png,jpg,pdf", 1048576)
if [saved] is empty:
    call render_error(400, "Upload rejected")
    return
```

Unduhan CSV aman:

```chant
import "./lib/export.chs"

mut csv: call csv_row(["id", "name"])
r: call csv_row(["1", [raw_name]])
csv = "[csv][r]"
call send_csv("users.csv", [csv])
```

## 4. Konfigurasi & Parameter

| `.env` / Fungsi | Default / Signature | Keterangan |
| --- | --- | --- |
| `UPLOAD_MAX_BYTES` | `1048576` | Batas maksimal ukuran file/body |
| `UPLOAD_DIR` | `./uploads` | Direktori penyimpanan di luar `public/` |
| `upload_save_safe` | `(raw_filename, content, allowed_exts, max_bytes) -> TEXT` | Mengembalikan nama file acak atau `""` |
| `csv_escape_cell` | `(value: TEXT) -> TEXT` | `[pure]` pelindung RFC 4180 & formula injection |

## 5. Implikasi Keamanan & Performa

Penamaan file hex acak mencegah penimpaan file yang sudah ada, dan penyimpanan di luar `public/` mencegah file unggahan diakses atau dieksekusi langsung lewat URL.

## 6. Kesalahan Umum

1. **Mengizinkan ekstensi `svg` atau `html` di `allowed_exts`:** File SVG/HTML dapat menyisipkan JavaScript bila disajikan ke browser.
2. **Mengirim nama file mentah ke `send_csv()`:** `send_csv()` otomatis fallback ke `"export.csv"` bila `csv_is_safe_filename()` menolak input.

## 7. Verifikasi

```bash
chant test --sanitize main.chs
chant test --sanitize tests/smoke_test.chs
```

---
Sebelumnya: [Rate Limiting](rate-limiting.md) | Berikutnya: [Internationalization (`i18n`)](../05-features-and-utilities/i18n.md)
