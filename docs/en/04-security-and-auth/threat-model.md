Language: **English** | [Bahasa Indonesia](../../id/04-security-and-auth/threat-model.md)

# Threat Model

## 1. Purpose

Catalog the web and systems threat classes `chs-fwww` mitigates by design and how compiler invariants (`[E002]`, `[E006]`) interact with runtime defenses.

## 2. Mental Model

Every external input (`route_param`, `query_param`, `input_text`, `env`, file reads) enters as `[TAINTED]` in `chant-lang`. The compiler blocks passing `[TAINTED]` data to shell commands (`[E006]`), forcing all subprocess invocations (`sqlite3`, `openssl`, `sendmail`, `./fwww_db`) to pass literal argument arrays via `execve()`.

## 3. Implementation & Working Example

| Threat | Defense in `chs-fwww` | Where Implemented |
| --- | --- | --- |
| Command Injection | `[E006]` taint tracking + shell-free `exec [...]` | `chant` compiler + `lib/` |
| SQL Injection | Parameterized `?` binding via `db_query_params` / `db_exec_params` | `lib/fwww.chs`, `runtime/fwww_*.c` |
| XSS (Stored/Reflected) | `html_escape()`, `render_page()` auto-escape, strict `CSP` | `lib/fwww.chs` |
| CSRF | Per-session `csrf_token()` + `csrf_verify()` + `SameSite=Lax` | `lib/session.chs` |
| CRLF Header / Log Injection | `sanitize_header_value()`, `log_clean_field()`, `mail_has_header_ctl()` | `lib/fwww.chs`, `lib/log.chs`, `lib/mail.chs` |
| Path Traversal | Strict regex + `..`/`/`/`\` rejection in `upload`, `i18n`, `export`, `fwww_net.c` | `lib/`, `runtime/fwww_net.c` |
| DoS / Slowloris / OOM | `CONTENT_LENGTH` bounds (`413`), header limit (`431`), idle timeout | `lib/fwww.chs`, `runtime/fwww_net.c` |
| CSV Formula Injection | Prefix `'` on `=`, `+`, `-`, `@`, `\t`, `\r` | `lib/export.chs` |

## 4. Configuration & Parameters

Verify taint flow and security invariants across the codebase at any time:

```bash
chant check --strict main.chs
chant check --audit main.chs
```

## 5. Security & Performance Implications

All mitigations operate inline in compiled C without external WAF dependencies, keeping memory overhead near zero.

## 6. Common Pitfalls

1. **Assuming `CSP` alone prevents XSS:** Always escape dynamic HTML values with `html_escape()`.
2. **Exposing project root instead of `public/` in Nginx/Caddy:** Leaks `.env` and `app.db` regardless of application-level checks.

## 7. Verification

```bash
./fwww test
```

---
Previous: [Transactions and WAL](../03-database/transactions-and-wal.md) | Next: [Security by Default](security-by-default.md)
