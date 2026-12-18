Language: **English** | [Bahasa Indonesia](../../id/07-reference/env-reference.md)

# Environment Reference (`.env`)

## 1. Purpose

Document every configuration variable recognized by `.env.example`, `lib/`, and `runtime/`.

## 2. Mental Model

`read_env_config(key, fallback)` checks OS process environment variables first, then reads `./.env` once per pass. Process environment variables always take precedence over `.env`.

## 3. Implementation & Working Example

```bash
cp .env.example .env
APP_ENV=production HTTP_PORT=9090 ./fwww_httpd
```

## 4. Configuration & Parameters

| Variable | Default | Used By |
| --- | --- | --- |
| `APP_ENV` | `development` | `lib/fwww.chs` (`development` \| `production`) |
| `TRANSPORT_MODE` | `http` | `.env.example` (`cgi` \| `http`) |
| `HTTP_PORT` | `8080` | `runtime/fwww_net.c`, `cli.chs` |
| `WORKER_COUNT` | `2` | `runtime/fwww_net.c`, `cli.chs` |
| `ARENA_BYTES` | `131072` | `runtime/fwww_net.c` (per-worker arena bytes) |
| `HTTP_IDLE_TIMEOUT` | `15` | `runtime/fwww_net.c` (seconds) |
| `DB_POOL_THREADS` | `4` | `runtime/fwww_net.c` (`postgres`/`mysql` pool) |
| `DB_DRIVER` | `sqlite` | `lib/fwww.chs` (`sqlite` \| `postgres` \| `mysql`) |
| `DB_TARGET` | `./app.db` | `lib/fwww.chs` (SQLite path or fallback DSN) |
| `DB_HOST` | `127.0.0.1` | `lib/fwww.chs` (`postgres`/`mysql`) |
| `DB_PORT` | `5432` | `lib/fwww.chs` (`5432` pg / `3306` mysql) |
| `DB_NAME` | `app` | `lib/fwww.chs` |
| `DB_USER` / `DB_PASS` | empty | `lib/fwww.chs` |
| `APP_SECRET` | `change-this-...` | `lib/session.chs`, `lib/api_auth.chs` |
| `LOG_PATH` | `./logs/app.log` | `lib/log.chs` |
| `RATE_LIMIT_MAX` | `20` | `lib/rate_limit.chs` |
| `RATE_LIMIT_WINDOW_SEC` | `60` | `lib/rate_limit.chs` |
| `UPLOAD_MAX_BYTES` | `1048576` | `lib/fwww.chs`, `runtime/fwww_net.c` |
| `UPLOAD_DIR` | `./uploads` | `lib/upload.chs` |
| `APP_LOCALE` | `en` | `lib/i18n.chs` |
| `MAIL_MODE` | `log` | `lib/mail.chs` (`log` \| `sendmail`) |
| `MAIL_FROM` | `noreply@example.local` | `lib/mail.chs` |
| `MAIL_LOG_PATH` | `./logs/mail.log` | `lib/mail.chs` |
| `API_TOKEN_TTL_SECONDS` | `86400` | `lib/api_auth.chs` |

## 5. Security & Performance Implications

Keep `.env` outside `public/` with restrictive permissions (`chmod 600 .env`).

## 6. Common Pitfalls

1. **Quoting values in `.env` with quotes (`APP_ENV="production"`):** `.env` parser treats quotes literally; write `APP_ENV=production`.
2. **Leaving `DB_DRIVER` empty:** Defaults to `sqlite`.

## 7. Verification

```bash
./fwww test
```

---
Previous: [CLI Reference (`./fwww`)](cli-reference.md) | Next: [Library API Reference (`lib/` & `core/`)](api-lib-reference.md)
