Language: **English** | [Bahasa Indonesia](../../id/03-database/transactions-and-wal.md)

# Transactions and WAL

## 1. Purpose

Explain atomic multi-statement transactions (`db_exec_tx`) and SQLite Write-Ahead Logging (`WAL`) concurrency configuration.

## 2. Mental Model

In CGI mode, each `db_exec()` call opens and closes a database connection via `./fwww_db` (or CLI). Because of this, calling `db_begin()` followed by a separate `db_exec()` in CGI mode does not share the same connection. Instead, `db_exec_tx(statements: LIST<TEXT>)` wraps all statements in a single `BEGIN IMMEDIATE; ... COMMIT;` batch (or `START TRANSACTION; ... COMMIT;` for MySQL) executed on one connection, rolling back atomically if any statement fails.

For SQLite concurrency, `fwww_sqlite.c` configures `PRAGMA journal_mode = WAL;`, `PRAGMA synchronous = NORMAL;`, `PRAGMA foreign_keys = ON;`, and `sqlite3_busy_timeout(g_db, 5000)` so concurrent readers do not block writers and writers wait up to 5 seconds instead of failing immediately with `SQLITE_BUSY`.

## 3. Implementation & Working Example

```chant
stmts: [
    "INSERT INTO users (name, email) VALUES ('Alice', 'alice@example.com');",
    "INSERT INTO users (name, email) VALUES ('Bob', 'bob@example.com');"
]
if not (call db_exec_tx([stmts])):
    call render_error(500, "Atomic batch transaction failed")
    return
```

## 4. Configuration & Parameters

| Helper / Pragma | Effect |
| --- | --- |
| `db_exec_tx(statements)` | Atomic `BEGIN IMMEDIATE ... COMMIT` batch on one connection |
| `db_begin()`, `db_commit()`, `db_rollback()` | Low-level wrappers intended for persistent connection sessions |
| `PRAGMA journal_mode = WAL;` | Concurrent readers + single writer without read locks |
| `busy_timeout = 5000` | Retries locked SQLite writes for up to 5,000 ms |

## 5. Security & Performance Implications

`WAL` + `synchronous = NORMAL` significantly increases SQLite write throughput under multi-worker `./fwww_httpd` without sacrificing crash safety.

## 6. Common Pitfalls

1. **Expecting `db_begin()` + `db_exec()` + `db_commit()` to span one transaction in CGI:** Use `db_exec_tx([stmts])` so all statements execute on the same connection.
2. **Copying `app.db` without `app.db-wal` and `app.db-shm` while live:** Always back up using `sqlite3 app.db ".backup ..."` (see [Backup and Recovery](../06-performance-and-ops/backup-and-recovery.md)).

## 7. Verification

```bash
sqlite3 app.db "PRAGMA journal_mode;"
```

---
Previous: [Queries and Codegen Micro-ORM](queries-and-models.md) | Next: [Threat Model](../04-security-and-auth/threat-model.md)
