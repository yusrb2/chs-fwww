Language: **English** | [Bahasa Indonesia](../../id/01-getting-started/quick-start.md)

# Quick Start

## 1. Purpose

Bootstrap a working local `chs-fwww` application with SQLite, apply initial migrations, and serve HTTP requests in under two minutes.

## 2. Mental Model

`cli.chs` compiles into `./fwww`, an Artisan-style developer CLI. It orchestrates `chant build` for `main.chs` -> `./app.cgi`, compiles `runtime/` into `./fwww_db` and `./fwww_httpd`, and manages database migrations. Process environment variables override `.env` values when both exist.

## 3. Implementation & Working Example

```bash
# 1. Create local configuration
cp .env.example .env

# 2. Compile the developer CLI
chant build cli.chs -o fwww

# 3. Apply SQL migrations and development seed data
./fwww migrate
./fwww db:seed

# 4. Build and launch the persistent epoll server
./fwww serve --fast
```

In a second terminal, query the health, metrics, and SSR user list endpoints:

```bash
curl -s http://127.0.0.1:8080/health
curl -i http://127.0.0.1:8080/users
```

## 4. Configuration & Parameters

| Step / Command | Default Output / Target | Description |
| --- | --- | --- |
| `cp .env.example .env` | `./.env` | Sets `APP_ENV=development`, `DB_DRIVER=sqlite`, `DB_TARGET=./app.db` |
| `./fwww migrate` | `./app.db` | Applies `migrations/001_create_users.sql` and `002_perf_hardening.sql` |
| `./fwww db:seed` | `./app.db` | Inserts initial sample rows from `seeds/seed.sql` |
| `./fwww serve --fast` | `127.0.0.1:8080` | Builds `./app.cgi`, `./fwww_db`, `./fwww_httpd` and starts `epoll` workers |

## 5. Security & Performance Implications

Running `./fwww serve --fast` compiles `fwww_httpd` with `-O3 -flto -DNDEBUG`, `TCP_NODELAY`, `Arena Allocator`, and `writev()`. Keep `APP_ENV=development` only locally; switch to `APP_ENV=production` and generate a strong `APP_SECRET` before public exposure.

## 6. Common Pitfalls

1. **Missing `.env` file:** `connect_db()` fails with `500` if neither `.env` nor `DB_DRIVER`/`DB_TARGET` environment variables are present.
2. **Stale `./fwww` binary after editing `cli.chs`:** Re-run `chant build cli.chs -o fwww` whenever `cli.chs` is modified.
3. **Port `8080` already in use:** Change `HTTP_PORT` in `.env` before running `./fwww serve --fast`.

## 7. Verification

```bash
./fwww migrate:status
./fwww test
```

---
Previous: [Prerequisites](prerequisites.md) | Next: [Project Structure](project-structure.md)
