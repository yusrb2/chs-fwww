Language: **English** | [Bahasa Indonesia](../../id/04-security-and-auth/rate-limiting.md)

# Rate Limiting

## 1. Purpose

Protect write and authentication endpoints from brute-force bursts using the atomic database-backed rate limiter in `lib/rate_limit.chs`.

## 2. Mental Model

`rate_limit_check(bucket_key, max_requests, window_sec)` tracks request counts per `bucket_key` (for example `"users_create:[ip]"`) in the `_rate_limits` table. `rate_hit()` performs a single atomic `INSERT ... ON CONFLICT(bucket) DO UPDATE SET hits = CASE WHEN reset_at <= ? THEN 1 ELSE hits + 1 END ... RETURNING hits;` query, eliminating read-then-write race conditions under parallel CGI workers. When `hits > max_requests`, it logs the event and renders `429 Too Many Requests` (`views/errors/429.html`).

## 3. Implementation & Working Example

```chant
ip: call client_ip()
if not (call rate_limit_check("users_create:[ip]", 0, 0)):
    return
```

Passing `0, 0` reads `RATE_LIMIT_MAX` (`20`) and `RATE_LIMIT_WINDOW_SEC` (`60`) from `.env`. You can also pass explicit per-route limits such as `rate_limit_check("login:[ip]", 5, 60)`.

## 4. Configuration & Parameters

| Parameter / `.env` | Default | Description |
| --- | --- | --- |
| `RATE_LIMIT_MAX` | `20` | Maximum requests allowed per window |
| `RATE_LIMIT_WINDOW_SEC` | `60` | Sliding/fixed window duration in seconds |
| `rate_limit_cleanup(now_epoch)` | `0` (`now`) | Deletes expired rows where `reset_at <= now_epoch` |

## 5. Security & Performance Implications

`migrations/002_perf_hardening.sql` adds `idx_rate_limits_reset_at` so `./fwww cleanup` purges expired rows without a full table scan.

## 6. Common Pitfalls

1. **Using a shared bucket key without IP or user ID:** Always namespace by client IP (`"login:[ip]"`) so one abusive client does not lock out all users.
2. **Never running `./fwww cleanup`:** Schedule `./fwww cleanup` via cron or systemd timer to keep `_rate_limits` small.

## 7. Verification

```bash
chant test --sanitize tests/smoke_test.chs
./fwww cleanup
```

---
Previous: [API Bearer Tokens](api-bearer-tokens.md) | Next: [Safe Files and CSV](safe-files-and-csv.md)
