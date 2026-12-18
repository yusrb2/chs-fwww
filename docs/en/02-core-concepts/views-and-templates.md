Language: **English** | [Bahasa Indonesia](../../id/02-core-concepts/views-and-templates.md)

# Views and Templates

## 1. Purpose

Describe how `chs-fwww` renders HTML pages safely using `views/layout.html`, partial templates, `html_escape()`, and automatic flash/CSRF injection.

## 2. Mental Model

Templates are plain `.html` files containing `{{placeholder}}` markers. `render_page()` automatically escapes `title` and `value` with `html_escape()`, injects one-time flash banners (`{{flash}}`) and CSRF tokens (`{{csrf}}`) via `session_render_bundle()`, and wraps the inner view in `views/layout.html`. For pre-assembled HTML fragments (such as table rows built from `views/users/row.html`), callers escape each cell individually and call `render_page_html()` or `render_page_vars()`.

## 3. Implementation & Working Example

```chant
# Single-slot auto-escaped view
call render_page(200, "views/message.html", "Notice", "msg", [raw_message])
```

Rendering a list with single-pass template loading before the loop:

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

## 4. Configuration & Parameters

| Function (`lib/fwww.chs`) | Auto-Escapes Body? | Injects Layout + CSRF + Flash? |
| --- | --- | --- |
| `render_view(status, view_path, key, value)` | Yes (`value`) | No (standalone view + `{{csrf}}`) |
| `render_page(status, view_path, title, key, value)` | Yes (`title`, `value`) | Yes |
| `render_page_html(status, view_path, title, key, trusted_html)` | `title` only | Yes |
| `render_page_vars(status, view_path, title, k1, v1, k2, v2)` | `title` only | Yes |

## 5. Security & Performance Implications

All dynamic HTML responses emit `Cache-Control: no-store, private` and full security headers (`CSP`, `X-Frame-Options: DENY`, `nosniff`). Loading `row_tpl` once before the loop avoids repeated disk reads on every row.

## 6. Common Pitfalls

1. **Calling `load_view()` inside `each rec in [records]`:** Causes redundant file I/O per row.
2. **Passing unescaped database columns to `render_page_html()`:** Enables stored XSS; escape every column via `html_escape()` first.

## 7. Verification

```bash
./fwww test
```

---
Previous: [Pure Validation (`[pure]`)](validation-pure.md) | Next: [Error Handling](error-handling.md)
