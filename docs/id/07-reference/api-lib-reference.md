Bahasa: [English](../../en/07-reference/api-lib-reference.md) | **Bahasa Indonesia**

# Referensi API Pustaka (`lib/` & `core/`)

## 1. Tujuan

Menyajikan indeks ringkas signature `task` publik pada seluruh modul `lib/*.chs` dan `core/validate.chs`.

## 2. Konsep Dasar

Modul di `lib/` menangani I/O, HTTP, database, kriptografi, dan utilitas; `core/validate.chs` hanya berisi validator `[pure]`.

## 3. Contoh Implementasi

Impor hanya modul yang dibutuhkan oleh fitur Anda:

```chant
import "../../lib/fwww.chs"
import "../../core/validate.chs"
```

## 4. Konfigurasi & Parameter

### `lib/fwww.chs`
- Routing & Request: `route() -> TEXT`, `route_match(pattern: TEXT) -> FLAG`, `route_param(pattern: TEXT, name: TEXT) -> TEXT`, `read_body() -> TEXT`, `input_text(body: TEXT, key: TEXT) -> TEXT`, `query_param(key: TEXT) -> TEXT`, `client_ip() -> TEXT`, `request_id() -> TEXT`
- Database: `connect_db() -> FLAG`, `db_driver() -> TEXT`, `db_target() -> TEXT`, `db_ping() -> FLAG`, `db_query_params(sql, params) -> LIST<TEXT>`, `db_query(sql) -> LIST<TEXT>`, `split_fields(record) -> LIST<TEXT>`, `db_exec_params(sql, params) -> FLAG`, `db_exec(sql) -> FLAG`, `db_exec_tx(statements) -> FLAG`
- Escaping & Response: `html_escape(raw) -> TEXT`, `sql_escape(raw) -> TEXT`, `url_decode(raw) -> TEXT`, `redirect(location)`, `render_json(status, json_body)`, `render_json_cached(status, json_body, cc_policy)`, `render_view(status, view_path, key, value)`, `render_page(status, view_path, title, key, value)`, `render_page_html(status, view_path, title, key, trusted_html)`, `render_page_vars(...)`, `render_cached_page(...)`, `render_error(status, technical_detail)`, `sse_begin()`, `sse_send(event_name, data)`

### `lib/session.chs` & `lib/auth.chs`
- Session/CSRF: `session_init() -> TEXT`, `session_id() -> TEXT`, `csrf_token() -> TEXT`, `csrf_verify(submitted_token) -> FLAG`, `flash_set(kind, message)`, `flash_take() -> TEXT`, `session_cleanup(max_age_sec) -> NUMBER`
- Auth & Role: `password_hash(plain) -> TEXT`, `password_verify(plain, hashed) -> FLAG`, `auth_login(user_id) -> FLAG`, `auth_logout()`, `auth_current_user_id() -> NUMBER`, `require_auth() -> FLAG`, `require_auth_json() -> FLAG`, `auth_set_role(role) -> FLAG`, `auth_current_role() -> TEXT`, `has_role(current_role, required_role) -> FLAG`, `require_role(required_role) -> FLAG`, `require_role_json(required_role) -> FLAG`

### `lib/api_auth.chs`, `lib/rate_limit.chs`, `lib/upload.chs`, `lib/export.chs`, `lib/i18n.chs`, `lib/mail.chs`, `lib/log.chs`, `lib/metrics.chs`
- `api_token_issue(subject, role, ttl_seconds) -> TEXT`, `api_token_verify(token) -> TEXT`, `bearer_token_from_header() -> TEXT`, `require_bearer() -> TEXT`
- `rate_limit_check(bucket_key, max_requests, window_sec) -> FLAG`, `rate_limit_cleanup(now_epoch) -> NUMBER`
- `upload_save_safe(raw_filename, content, allowed_exts, max_bytes) -> TEXT`
- `csv_escape_cell(value) -> TEXT`, `csv_row(cells: LIST<TEXT>) -> TEXT`, `csv_is_safe_filename(filename) -> FLAG`, `send_csv(filename, csv_body)`
- `i18n_load(locale) -> FLAG`, `t(key) -> TEXT`
- `mail_send(recipient, subject, body) -> FLAG`
- `log_info(context, message)`, `log_error(context, message)`
- `health_handler()`, `metrics_handler()`

### `core/validate.chs` (`[pure]`)
- `validate_email`, `validate_min_len`, `validate_max_len`, `validate_numeric`, `validate_in`, `is_positive_id`, `is_length_between`, `is_valid_email`, `validate_name_error`, `validate_email_error`, `validate_id_error`, `validate_search_error`

## 5. Implikasi Keamanan & Performa

Seluruh input `[TAINTED]` tetap dilacak lintas modul oleh compiler `chant`.

## 6. Kesalahan Umum

1. **Mengimpor `main.chs` dari file library:** Jangan membuat dependensi melingkar.
2. **Menulis statement imperatif di level atas modul `lib/`:** Ditolak compiler dengan `[E011]`.

## 7. Verifikasi

```bash
chant check --strict main.chs
chant inspect core/validate.chs
```

---
Sebelumnya: [Referensi Environment (`.env`)](env-reference.md) | Berikutnya: [Pemecahan Masalah](troubleshooting.md)
