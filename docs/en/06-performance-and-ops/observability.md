Language: **English** | [Bahasa Indonesia](../../id/06-performance-and-ops/observability.md)

# Observability

## 1. Purpose

Monitor service health (`GET /health`), export Prometheus metrics (`GET /metrics`), and correlate requests to `logs/app.log` via `X-Request-Id`.

## 2. Mental Model

`lib/metrics.chs` exposes two zero-bloat endpoints:
- `GET /health` runs `db_ping()` (`SELECT 1`) and returns `200 OK` (`{"status":"ok","db":"up","driver":"..."}`) or `503 Service Unavailable`.
- `GET /metrics` reads `FWWW_METRIC_REQUESTS`, `FWWW_METRIC_ERRORS`, `FWWW_METRIC_304`, `FWWW_METRIC_BYTES`, and `FWWW_METRIC_ACTIVE` passed from `fwww_httpd` worker memory (zero disk I/O) and formats Prometheus v0.0.4 exposition text.

Every response carries `X-Request-Id`, and `lib/log.chs` prefixes every `INFO`/`ERROR` log line with `req_id=<id>`.

## 3. Implementation & Working Example

```bash
curl -s http://127.0.0.1:8080/health
curl -s http://127.0.0.1:8080/metrics
curl -i -H "X-Request-Id: trace-check-42" http://127.0.0.1:8080/missing
grep "req_id=trace-check-42" logs/app.log
```

## 4. Configuration & Parameters

| Metric / Field | Type | Meaning |
| --- | --- | --- |
| `fwww_requests_total` | `counter` | Total HTTP requests handled by worker |
| `fwww_errors_total` | `counter` | Total 5xx / internal HTTP error responses |
| `fwww_responses_304_total` | `counter` | Total `304 Not Modified` cache hits |
| `fwww_bytes_sent_total` | `counter` | Total bytes written via `writev()` |
| `fwww_active_connections` | `gauge` | Current open connections |
| `fwww_db_up` | `gauge` | `1` when `db_ping()` succeeds, `0` otherwise |

## 5. Security & Performance Implications

Reading worker counters from environment variables requires zero disk reads on `GET /metrics`. `X-Request-Id` is strictly validated (`^[A-Za-z0-9._-]{1,64}$`) to block log and header injection.

## 6. Common Pitfalls

1. **Expecting `FWWW_METRIC_*` counters to increment in raw CGI mode without `fwww_httpd`:** In raw CGI without `fwww_httpd`, counters default to `0`.
2. **Neglecting log rotation for `logs/app.log`:** Configure `logrotate` in production.

## 7. Verification

```bash
./fwww test
```

---
Previous: [Benchmarking](benchmarking.md) | Next: [Production Deployment](deployment.md)
