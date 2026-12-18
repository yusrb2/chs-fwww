Language: **English** | [Bahasa Indonesia](../../id/07-reference/cli-reference.md)

# CLI Reference (`./fwww`)

## 1. Purpose

Complete reference for every command implemented in `cli.chs` (`./fwww`).

## 2. Mental Model

Compile `cli.chs` once (`chant build cli.chs -o fwww`), then use `./fwww <command>` for building, migrating, scaffolding, testing, benchmarking, and cleanup.

## 3. Implementation & Working Example

```bash
chant build cli.chs -o fwww
./fwww help
```

## 4. Configuration & Parameters

| Command | Arguments / Flags | Description |
| --- | --- | --- |
| `./fwww help` | `--help`, `-h` | Print command summary |
| `./fwww build` | `[--db=sqlite\|postgres\|mysql] [--native]` | Build `./app.cgi`, `./fwww_db`, and `./fwww_httpd` |
| `./fwww serve` | `[--fast] [--native]` | Start Python CGI dev server or `epoll` `./fwww_httpd` (`--fast`) |
| `./fwww watch` | — | Poll `.chs` files and auto-rebuild `./app.cgi` |
| `./fwww test` | — | Run isolated CGI + `epoll` integration tests (17 checks) |
| `./fwww bench` | `[--native]` | Run 1,000 `/public/style.css` + 200 `/` keep-alive requests & check `VmRSS` |
| `./fwww cleanup` | — | Purge expired `_rate_limits` rows and stale `logs/.flash_*` / `.auth_*` |
| `./fwww migrate` | — | Apply `PENDING` files in `migrations/*.sql` |
| `./fwww migrate:rollback` | — | Execute `<stem>.down.sql` for latest applied migration |
| `./fwww migrate:status` | — | Print `APPLIED` / `PENDING` table |
| `./fwww db:seed` | — | Run `seeds/seed.sql` |
| `./fwww make:model` | `<table>` | Generate `models/<singular>.chs` from `schema.sql` |
| `./fwww make:feature` | `<domain>` or `--from-schema <table>` | Scaffold handlers & views |
| `./fwww make:view` | `<domain/name>` | Create `views/<domain>/<name>.html` |
| `./fwww make:core` | `<name>` | Create `[pure]` module `core/<name>.chs` + test file |
| `./fwww route:list` | — | Parse `main.chs` and list registered routes |

## 5. Security & Performance Implications

All scaffolding commands validate identifiers with `cli_is_safe_ident()` / `cli_is_safe_table()` (`[a-z0-9_]`) to block path traversal.

## 6. Common Pitfalls

1. **Running `./fwww test` without `libsqlite3-dev` or `python3`:** Both are required for `./fwww_httpd` and the test harness.
2. **Forgetting to rebuild `./fwww` after editing `cli.chs`:** Re-run `chant build cli.chs -o fwww`.

## 7. Verification

```bash
./fwww help
./fwww route:list
```

---
Previous: [Backup and Recovery](../06-performance-and-ops/backup-and-recovery.md) | Next: [Environment Reference (`.env`)](env-reference.md)
