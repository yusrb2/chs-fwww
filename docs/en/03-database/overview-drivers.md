Language: **English** | [Bahasa Indonesia](../../id/03-database/overview-drivers.md)

# Database Drivers Overview

## 1. Purpose

Explain the pluggable C database contract (`runtime/fwww_db.h`) supporting SQLite, PostgreSQL, and MySQL/MariaDB via `.env` and `./fwww build --db=`.

## 2. Mental Model

`lib/fwww.chs` dispatches parameterized queries (`?`) to `./fwww_db` (`runtime/fwww_db_cli.c`), which links **exactly one** driver implementation:
- `sqlite` (`runtime/fwww_sqlite.c`, `-lsqlite3`): single persistent connection per worker, WAL, `busy_timeout=5000`, 16-slot prepared statement cache.
- `postgres` (`runtime/fwww_pg.c`, `-lpq`): rewrites `?` placeholders into `$1, $2, ...` (`pg_rewrite_placeholders`) while skipping quoted literals, plus a `DB_POOL_THREADS` worker thread-pool + `eventfd` for non-blocking `epoll`.
- `mysql` (`runtime/fwww_mysql.c`, `-lmariadb`): uses `MYSQL_STMT` binary binding + `DB_POOL_THREADS` worker pool + `eventfd`.

If `./fwww_db` has not been compiled, `lib/fwww.chs` falls back to `sqlite3`, `psql`, or `mysql` CLI binaries shell-free.

## 3. Implementation & Working Example

```bash
# Default SQLite build
./fwww build --db=sqlite

# PostgreSQL build (requires libpq-dev)
./fwww build --db=postgres

# MySQL / MariaDB build (requires libmariadb-dev)
./fwww build --db=mysql
```

Configure `.env` for PostgreSQL or MySQL using `build_network_dsn()` fields:

```ini
DB_DRIVER=postgres
DB_HOST=127.0.0.1
DB_PORT=5432
DB_NAME=app
DB_USER=postgres
DB_PASS=secret
DB_POOL_THREADS=4
```

## 4. Configuration & Parameters

| Driver | C Source | Link Flag | Placeholder Handling | Concurrency Model |
| --- | --- | --- | --- | --- |
| `sqlite` | `fwww_sqlite.c` | `-lsqlite3` | Native `?` | 1 persistent conn + WAL + stmt cache |
| `postgres` | `fwww_pg.c` | `-lpq` | Rewritten `?` -> `$1,$2,...` | `pthread` pool (`DB_POOL_THREADS`) + `eventfd` |
| `mysql` | `fwww_mysql.c` | `-lmariadb` | Native `?` (`MYSQL_STMT`) | `pthread` pool (`DB_POOL_THREADS`) + `eventfd` |

## 5. Security & Performance Implications

All drivers bind parameters out-of-band without `/bin/sh` (`[E006]`), preventing SQL injection structurally. Linking only one driver keeps binary size minimal.

## 6. Common Pitfalls

1. **Switching `DB_DRIVER` in `.env` without rebuilding `./fwww_db`:** Run `./fwww build --db=<driver>` after changing drivers.
2. **Assuming `fwww_pg.c` / `fwww_mysql.c` compile without dev headers:** Install `libpq-dev` or `libmariadb-dev` before building those drivers.

## 7. Verification

```bash
./fwww_db ping sqlite ./app.db
curl -s http://127.0.0.1:8080/health
```

---
Previous: [Error Handling](../02-core-concepts/error-handling.md) | Next: [Migrations and Seeds](migrations-and-seeds.md)
