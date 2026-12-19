# `chs-fwww`

A **low-magic**, **zero-bloat** Server-Side Rendering (SSR) and HTTP API foundation for `chant-lang` (`.chs`). Compiled directly into native 64-bit ELF binaries (`./app.cgi`, `./fwww`, `./fwww_db`, and the non-blocking Linux `epoll` HTTP/1.1 worker `./fwww_httpd`).

## Quick Install

Install `fwww` globally to `~/.local/bin/fwww` and the blank project skeleton to `~/.local/share/chs-fwww/skeleton` (no `sudo` required):

```bash
# Option 1: One-liner via curl
curl -fsSL https://raw.githubusercontent.com/yusrb2/chs-fwww/main/install.sh | sh

# Option 2: From local clone
git clone https://github.com/yusrb2/chs-fwww.git
cd chs-fwww
bash install.sh
```

## Create Blank Project

```bash
fwww new my-app
cd my-app
fwww serve --fast
```

## Quick Start (Full Starter Repository)

```bash
cp .env.example .env
chant build cli.chs -o fwww
./fwww migrate
./fwww db:seed
./fwww serve --fast
```

Verify the default endpoints and test suite:

```bash
curl -i http://127.0.0.1:8080/health
curl -i http://127.0.0.1:8080/users
./fwww test
./fwww bench
```

## HTTP Hardening & Zero-Copy Helpers

`lib/http_hardening.chs` provides opt-in, `# @pure`-verified helpers for HTTP/CGI request handling and response hardening without external dependencies:

- **Bounded Body Reading:** `check_body_size(content_len_raw, max_bytes)` and `read_body_bounded(max_bytes)` enforce `CONTENT_LENGTH` limits (default `1048576` bytes, returning `413` or `400`).
- **Zero-Copy Routing & Query/Form Parsing:** `match_route_slice(pattern, actual_path)`, `parse_query_slice(query)`, `parse_form_urlencoded(encoded)`, and `url_decode_strict(raw)` operate on `SLICE` views and reject malformed `%XX` sequences.
- **Security Headers & Output Escaping:** `set_safe_header`, `with_security_headers` (`X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`), `escape_html`, `resolve_static_path` (blocks `..` traversal and null bytes), and `method_not_allowed_response` (`405` + `Allow`).
- **Single-Flush Writer, ETag & Cookies:** `build_http_response`, `flush_http_response`, `conditional_get_response` (`304 Not Modified` on `If-None-Match` match), `parse_cookies`, and `format_set_cookie` (`HttpOnly; SameSite=Lax`, optional `Secure`, CRLF/semicolon rejection).
- **JSON & Access Logging:** `parse_json_body` (via `chs-json` with `line:col` diagnostics), `json_response`, and `log_access_stderr`.

Run the hardening unit suite:

```bash
chant test tests/hardening_test.chs
```

## Documentation

Select your preferred language:

- **English:** [docs/en/index.md](docs/en/index.md)
- **Bahasa Indonesia:** [docs/id/index.md](docs/id/index.md)
- **Language Hub:** [docs/index.md](docs/index.md)
