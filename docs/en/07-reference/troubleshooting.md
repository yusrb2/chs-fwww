Language: **English** | [Bahasa Indonesia](../../id/07-reference/troubleshooting.md)

# Troubleshooting

## 1. Purpose

Diagnose and resolve common compiler, database, and runtime issues in `chs-fwww`.

## 2. Mental Model

Most errors stem from one of four sources: `.env` configuration (`500` on startup), missing system C dev headers during `./fwww build`, Chant compiler invariants (`[E005]`, `[E006]`, `[E011]`), or stale SQLite WAL/lock state.

## 3. Implementation & Working Example

Inspect logs by `X-Request-Id` and verify DB connectivity:

```bash
tail -n 30 logs/app.log
./fwww_db ping sqlite ./app.db
```

## 4. Configuration & Parameters

| Symptom | Cause | Fix |
| --- | --- | --- |
| `500 Internal Server Error` on all routes | Missing `.env` or invalid `DB_DRIVER` | Copy `.env.example` to `.env` and run `./fwww migrate` |
| `gcc` error `sqlite3.h: No such file` | Missing `libsqlite3-dev` | `sudo apt-get install -y libsqlite3-dev` |
| `gcc` error `libpq-fe.h` / `mysql.h` missing | Optional DB headers not installed | Install `libpq-dev` / `libmariadb-dev` or use `--db=sqlite` |
| `[E005] Complexity Depth Limit Exceeded` | Nesting > 3 levels | Flatten with `if ... return` guard clauses or helper `task` |
| `[E011] Imperative Statement in Imported Module` | Top-level `test` or `mut` in `lib/` or `core/` | Move `test` blocks to `tests/smoke_test.chs` or `main.chs` |
| `403 Forbidden` on `POST` | Missing or expired `_csrf` token | Ensure `{{csrf}}` hidden field is in the HTML `<form>` |

## 5. Security & Performance Implications

Never silence `[E005]`, `[E006]`, or `[E011]` with workarounds; they enforce shallow complexity, shell-injection safety, and concurrency isolation.

## 6. Common Pitfalls

1. **Running `chant` from an outdated binary in `~/.local/bin`:** Set `CHANT_BIN` to the latest `chant` (`>= 1.1.0`) binary.
2. **Debugging `APP_ENV=production` without checking `logs/app.log`:** Technical details are intentionally hidden from HTTP output in production.

## 7. Verification

```bash
./fwww test
```

---
Previous: [Library API Reference (`lib/` & `core/`)](api-lib-reference.md) | Next: [Glossary](../glossary.md)
