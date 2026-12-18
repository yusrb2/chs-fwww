Language: **English** | [Bahasa Indonesia](../../id/04-security-and-auth/safe-files-and-csv.md)

# Safe Files and CSV

## 1. Purpose

Prevent path traversal, arbitrary file execution, and spreadsheet CSV Formula Injection using `lib/upload.chs` and `lib/export.chs`.

## 2. Mental Model

User-supplied filenames and spreadsheet cells are untrusted:
- `upload_save_safe(raw_filename, content, allowed_exts, max_bytes)` rejects `..`, `/`, `\`, verifies extension against an explicit CSV allowlist, enforces `max_bytes` (plus actual disk size via `stat -c %s`), and writes `<32-hex>.<ext>` under `UPLOAD_DIR` (`./uploads`) outside `public/`.
- `csv_escape_cell()` prefixes leading `=`, `+`, `-`, `@`, `\t`, `\r` with `'` and quotes cells containing `,`, `"`, `\r`, or `\n` per RFC 4180. `send_csv()` validates `filename` with `csv_is_safe_filename()`.

## 3. Implementation & Working Example

```chant
saved: call upload_save_safe([raw_name], [raw_bytes], "txt,png,jpg,pdf", 1048576)
if [saved] is empty:
    call render_error(400, "Upload rejected")
    return
```

Safe CSV download:

```chant
import "./lib/export.chs"

mut csv: call csv_row(["id", "name"])
r: call csv_row(["1", [raw_name]])
csv = "[csv][r]"
call send_csv("users.csv", [csv])
```

## 4. Configuration & Parameters

| `.env` / Function | Default / Signature | Description |
| --- | --- | --- |
| `UPLOAD_MAX_BYTES` | `1048576` | Max upload/body byte limit |
| `UPLOAD_DIR` | `./uploads` | Target directory outside `public/` |
| `upload_save_safe` | `(raw_filename, content, allowed_exts, max_bytes) -> TEXT` | Returns generated filename or `""` |
| `csv_escape_cell` | `(value: TEXT) -> TEXT` | `[pure]` RFC 4180 + formula injection guard |

## 5. Security & Performance Implications

Randomized hex filenames prevent overwriting existing files or guessing upload paths. Storing outside `public/` prevents direct browser execution of uploaded content.

## 6. Common Pitfalls

1. **Allowing `svg` or `html` in `allowed_exts`:** SVG/HTML files can embed executable JavaScript if ever served inline.
2. **Passing unvalidated user filenames to `send_csv()`:** `send_csv()` falls back to `"export.csv"` if `csv_is_safe_filename()` returns `false`.

## 7. Verification

```bash
chant test --sanitize main.chs
chant test --sanitize tests/smoke_test.chs
```

---
Previous: [Rate Limiting](rate-limiting.md) | Next: [Internationalization (`i18n`)](../05-features-and-utilities/i18n.md)
