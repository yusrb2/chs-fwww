Language: **English** | [Bahasa Indonesia](../../id/05-features-and-utilities/export-csv.md)

# CSV Export

## 1. Purpose

Generate RFC 4180 CSV downloads safely using `lib/export.chs` while blocking CSV Formula Injection and `Content-Disposition` traversal.

## 2. Mental Model

`csv_escape_cell(value)` checks whether `value` begins with `=`, `+`, `-`, `@`, `\t`, or `\r`; if so, it prepends `'`. Next, if the cell contains `,`, `"`, `\r`, or `\n`, it doubles internal quotes and wraps the cell in `"..."`. `csv_row(cells)` joins escaped cells with `,` and terminates with `\r\n`. `send_csv(filename, csv_body)` validates `filename` via `csv_is_safe_filename()` (defaulting to `"export.csv"` on invalid input) and writes download headers.

## 3. Implementation & Working Example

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

## 4. Configuration & Parameters

| Function (`lib/export.chs`) | Signature | Purity / Headers |
| --- | --- | --- |
| `csv_escape_cell` | `(value: TEXT) -> TEXT` | `[pure]` |
| `csv_row` | `(cells: LIST<TEXT>) -> TEXT` | `[pure]` |
| `csv_is_safe_filename` | `(filename: TEXT) -> FLAG` | `[pure]` |
| `send_csv` | `(filename: TEXT, csv_body: TEXT) -> void` | Emits `Content-Type: text/csv; charset=utf-8`, `Content-Disposition`, `nosniff`, `no-store`, `X-Request-Id` |

## 5. Security & Performance Implications

Formula prefixing neutralizes `=CMD|' /C calc'!A0` payloads in Excel and LibreOffice Calc. `X-Content-Type-Options: nosniff` prevents MIME sniffing.

## 6. Common Pitfalls

1. **Using `\n` instead of `\r\n` manually:** Always use `csv_row()` for RFC 4180 compliance.
2. **Skipping `csv_escape_cell()` on numeric-looking user text:** Attackers can submit `+1+1` or `-2+3` in text fields.

## 7. Verification

```bash
chant test --sanitize tests/smoke_test.chs
```

---
Previous: [HTTP Caching (`ETag`)](caching-etag.md) | Next: [Fast Mode Architecture](../06-performance-and-ops/architecture-fast.md)
