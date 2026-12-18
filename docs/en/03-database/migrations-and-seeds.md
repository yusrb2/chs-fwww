Language: **English** | [Bahasa Indonesia](../../id/03-database/migrations-and-seeds.md)

# Migrations and Seeds

## 1. Purpose

Manage versioned SQL schema changes (`migrations/*.sql` + `*.down.sql`) tracked in `_migrations` and populate development data from `seeds/seed.sql`.

## 2. Mental Model

`./fwww migrate` creates `_migrations` if missing, scans `migrations/*.sql` in lexicographical order, skips versions already present in `_migrations`, executes each pending SQL file via `./fwww_db exec-file` (or driver CLI fallback), and inserts the filename into `_migrations`. `./fwww migrate:rollback` looks up the latest applied version and executes its matching `<stem>.down.sql` file.

## 3. Implementation & Working Example

```bash
./fwww migrate:status
./fwww migrate
./fwww db:seed
./fwww migrate:rollback
```

## 4. Configuration & Parameters

| CLI Command | Source Files | Behavior |
| --- | --- | --- |
| `./fwww migrate` | `migrations/*.sql` | Applies all `PENDING` up migrations in order |
| `./fwww migrate:status` | `migrations/*.sql` vs `_migrations` | Prints `APPLIED` or `PENDING` per file |
| `./fwww migrate:rollback` | `migrations/<stem>.down.sql` | Reverts latest migration; refuses if `.down.sql` is missing |
| `./fwww db:seed` | `seeds/seed.sql` | Executes development seed SQL |

## 5. Security & Performance Implications

Running `migrations/001_create_users.sql` and `002_perf_hardening.sql` enables SQLite `WAL`, creates indexes on `users(email)` and `_rate_limits(reset_at)`, and eliminates full-table scans on lookups and cleanup.

## 6. Common Pitfalls

1. **Editing an already-applied migration file:** `_migrations` skips files whose filename is already recorded; add a new numbered migration instead.
2. **Non-idempotent `seeds/seed.sql`:** Use `INSERT OR IGNORE` so re-running `./fwww db:seed` does not fail on unique constraints.

## 7. Verification

```bash
./fwww migrate:status
```

---
Previous: [Database Drivers Overview](overview-drivers.md) | Next: [Queries and Codegen Micro-ORM](queries-and-models.md)
