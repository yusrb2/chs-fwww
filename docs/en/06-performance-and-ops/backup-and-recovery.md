Language: **English** | [Bahasa Indonesia](../../id/06-performance-and-ops/backup-and-recovery.md)

# Backup and Recovery

## 1. Purpose

Provide safe hot-backup and restore procedures for SQLite WAL databases, `.env` secrets, and `uploads/` files.

## 2. Mental Model

Copying `app.db` with `cp` while SQLite is in `WAL` mode risks corrupting or omitting uncommitted transactions residing in `app.db-wal`. Always use SQLite's online backup API (`sqlite3 app.db ".backup ..."`), or `pg_dump` / `mysqldump` for Postgres/MySQL, alongside archiving `uploads/` and `.env` (stored encrypted off-host).

## 3. Implementation & Working Example

```bash
# Hot SQLite WAL backup
sqlite3 /opt/chs-fwww/app.db ".backup /backups/app-$(date -u +%Y%m%d).db"

# Archive uploads safely
tar -czf /backups/uploads-$(date -u +%Y%m%d).tar.gz -C /opt/chs-fwww uploads/

# Restore SQLite backup cleanly (stop server first)
sudo systemctl stop chs-fwww
cp /backups/app-20261218.db /opt/chs-fwww/app.db
rm -f /opt/chs-fwww/app.db-wal /opt/chs-fwww/app.db-shm
sudo systemctl start chs-fwww
```

## 4. Configuration & Parameters

| Asset | Backup Tool | Restore Requirement |
| --- | --- | --- |
| SQLite (`app.db`) | `sqlite3 ... ".backup ..."` | Stop `fwww_httpd`, remove stale `-wal`/`-shm` |
| PostgreSQL | `pg_dump -Fc` | `pg_restore` |
| MySQL / MariaDB | `mysqldump --single-transaction` | `mysql < dump.sql` |
| `uploads/` & `.env` | `tar -czf` (encrypted off-site) | Restore permissions outside `public/` |

## 5. Security & Performance Implications

`sqlite3 ".backup"` uses shared read locks cleanly without blocking active readers. Store backups outside `public/` and encrypt `.env` backups.

## 6. Common Pitfalls

1. **Copying `app.db` with `cp` while ignoring `app.db-wal`:** Leaves recent WAL commits behind.
2. **Leaving stale `.db-wal` / `.db-shm` files when restoring an older `.db` snapshot:** Always remove `-wal`/`-shm` before restarting.

## 7. Verification

```bash
sqlite3 /backups/app-20261218.db "PRAGMA integrity_check;"
```

---
Previous: [Production Deployment](deployment.md) | Next: [CLI Reference (`./fwww`)](../07-reference/cli-reference.md)
