Language: **English** | [Bahasa Indonesia](../../id/03-database/queries-and-models.md)

# Queries and Codegen Micro-ORM

## 1. Purpose

Explain parameterized SQL queries (`db_query_params`, `db_exec_params`), structured `\x1f`/`\x1e` record decoding, and Codegen Micro-ORM generation via `./fwww make:model`.

## 2. Mental Model

Instead of a runtime reflection ORM, `./fwww make:model <table>` parses `CREATE TABLE <table> (...)` in `schema.sql` and generates thin, static Chant CRUD functions in `models/<singular>.chs` (`<singular>_all`, `_find`, `_create`, `_delete`, plus `_count`, `_paginate`, `_search`, `_update` in `models/user.chs`). Every query uses explicit `?` placeholders.

Rows returned by `db_query_params()` are delimited by ASCII `\x1e` (rows) and `\x1f` (columns via `split_fields()`), preventing commas, pipes, or newlines in user data from corrupting column parsing.

## 3. Implementation & Working Example

Generate a model from `schema.sql`:

```bash
./fwww make:model users
```

Querying and creating records in `features/`:

```chant
rows: call user_paginate(20, 0)
each rec in [rows]:
    fields: call split_fields([rec])
    get [fields][0] -> [id] or skip
    get [fields][1] -> [name] or skip

ok: call user_create([name], [email])
```

Direct parameterized query without a model helper:

```chant
found: call db_query_params("SELECT id, name FROM users WHERE email = ?;", [[email]])
```

## 4. Configuration & Parameters

| Primitive (`lib/fwww.chs`) | Signature | Return |
| --- | --- | --- |
| `db_query_params` | `(sql: TEXT, params: LIST<TEXT>)` | `LIST<TEXT>` (each item is one `\x1f`-delimited row) |
| `db_query` | `(sql: TEXT)` | `LIST<TEXT>` (zero-parameter SELECT) |
| `split_fields` | `(record: TEXT)` | `LIST<TEXT>` (columns in SELECT order) |
| `db_exec_params` | `(sql: TEXT, params: LIST<TEXT>)` | `FLAG` (`true` on exit 0) |
| `db_exec` | `(sql: TEXT)` | `FLAG` (zero-parameter write) |

## 5. Security & Performance Implications

Parameter values are passed via `execve()` (`pack_params_us`) into `./fwww_db` and bound as `SQLITE_STATIC` / `PQexecParams` / `MYSQL_STMT`, neutralizing SQL injection. SQLite also caches up to 16 prepared statements in `fwww_sqlite.c`.

## 6. Common Pitfalls

1. **String-interpolating variables into SQL strings:** Never write `"SELECT * FROM users WHERE id = [id]"`; always use `?` + `[id]` in `params`.
2. **Splitting query rows by `,` or `|`:** Always use `split_fields([rec])` (`\x1f`).

## 7. Verification

```bash
./fwww test
```

---
Previous: [Migrations and Seeds](migrations-and-seeds.md) | Next: [Transactions and WAL](transactions-and-wal.md)
