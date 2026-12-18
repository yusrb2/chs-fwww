Language: **English** | [Bahasa Indonesia](../../id/01-getting-started/prerequisites.md)

# Prerequisites

## 1. Purpose

Identify the system compiler, C headers, and CLI utilities required to build and run `chs-fwww` in both CGI and persistent `epoll` modes.

## 2. Mental Model

`chs-fwww` has zero third-party framework packages. Instead, the `chant` compiler emits C11 code and links against standard Linux system libraries (`libc`, `pthread`, and your chosen database client library). Standard UNIX tools (`openssl`, `python3`, `date`) are invoked shell-free via `execve()` for PBKDF2 hashing, Base64URL encoding, and test harnesses.

## 3. Implementation & Working Example

Verify required tools on Linux (Debian/Ubuntu example):

```bash
sudo apt-get update
sudo apt-get install -y gcc libsqlite3-dev sqlite3 openssl python3
```

Optional database development headers (install only if you target `DB_DRIVER=postgres` or `DB_DRIVER=mysql`):

```bash
# PostgreSQL driver (fwww_pg.c)
sudo apt-get install -y libpq-dev postgresql-client

# MySQL / MariaDB driver (fwww_mysql.c)
sudo apt-get install -y libmariadb-dev mariadb-client
```

## 4. Configuration & Parameters

| Dependency | Required For | Notes |
| --- | --- | --- |
| `chant` (`>= 1.1.0`) | Compiling `.chs` -> ELF | Set `CHANT_BIN` if not in `PATH` |
| `gcc` (C11, LTO) | Compiling `app.cgi`, `fwww_db`, `fwww_httpd` | Supports `-O3 -flto -DNDEBUG` |
| `libsqlite3-dev` + `sqlite3` | Default SQLite driver & migrations | Required by `./fwww test` and `./fwww bench` |
| `openssl` | `password_hash`, `session_id`, `api_token_issue` | Invoked shell-free (`[E006]`) |
| `python3` | `./fwww serve`, `./fwww test`, `./fwww bench`, `api_b64url_*` | Test driver and URL-safe Base64 helper |
| `libpq-dev` / `libmariadb-dev` | Optional Postgres / MySQL drivers | Linked only when `--db=postgres` or `--db=mysql` |

## 5. Security & Performance Implications

Linking only the single active DB driver keeps `./fwww_db` and `./fwww_httpd` small and reduces attack surface. Installing unused DB client libraries is unnecessary.

## 6. Common Pitfalls

1. **Missing `libsqlite3-dev` when `sqlite3` CLI is installed:** `sqlite3` provides the CLI binary, whereas `fwww_sqlite.c` requires `<sqlite3.h>` and `libsqlite3.so` from `libsqlite3-dev`.
2. **Using an outdated `chant` binary in `PATH`:** Set `export CHANT_BIN=/path/to/chant` so `./fwww` invokes the intended compiler version.

## 7. Verification

```bash
command -v chant gcc sqlite3 openssl python3
pkg-config --modversion sqlite3
```

---
Previous: [Index](../index.md) | Next: [Quick Start](quick-start.md)
