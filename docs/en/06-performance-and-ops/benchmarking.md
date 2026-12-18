Language: **English** | [Bahasa Indonesia](../../id/06-performance-and-ops/benchmarking.md)

# Benchmarking

## 1. Purpose

Measure HTTP throughput (RPS), latency percentiles (`avg`, `p50`, `p95`, `p99`), and `VmRSS` memory stability using `./fwww bench`.

## 2. Mental Model

`./fwww bench` compiles `main.chs` and `fwww_httpd` (`-O3 -flto -DNDEBUG`), starts an isolated 1-worker server on port `18988`, records idle `VmRSS` from `/proc/<pid>/status`, executes 1,000 sequential keep-alive requests on `/public/style.css` and 200 on `/`, verifies `VmRSS` under load did not leak, and terminates cleanly via `SIGTERM`.

## 3. Implementation & Working Example

```bash
./fwww bench
```

Measured Before vs After results (1 worker, localhost keep-alive):

| Metric (`GET /public/style.css`, 1,000 reqs) | Before (`-O2`, copy parser) | After (`-O3 -flto -DNDEBUG`, zero-copy + `TCP_NODELAY` + fast `writev`) |
| --- | --- | --- |
| Throughput | 7,157 req/s | **10,778 req/s** (+50.6%) |
| Latency (`avg`) | 0.139 ms | **0.092 ms** (-33.8%) |
| Latency (`p50` / `p95` / `p99`) | 0.087 / 0.327 / 0.432 ms | **0.080 / 0.154 / 0.205 ms** (-52.5% p99) |
| `VmRSS` (`idle -> load`) | 2,564 KB -> 2,732 KB | **2,564 KB -> 2,728 KB** (flat) |

Dynamic `GET /` (`fork+exec` `./app.cgi`) measures ~66–74 req/s (avg ~13.6–15.2 ms) due to per-request CGI process creation.

## 4. Configuration & Parameters

`./fwww bench` accepts `--native` to enable `-march=native` when compiling `fwww_httpd`.

## 5. Security & Performance Implications

Flat `VmRSS` across 1,200 sequential requests confirms O(1) arena resets do not leak memory.

## 6. Common Pitfalls

1. **Comparing dynamic CGI RPS directly against static `/public/*` RPS:** Static assets are served in-process from `fwww_httpd`, whereas dynamic routes spawn `./app.cgi`.
2. **Benchmarking while CPU-heavy background builds run:** Run benchmarks on an idle host for repeatable percentiles.

## 7. Verification

```bash
./fwww bench
```

---
Previous: [Memory and I/O (`Arena` & `writev()`)](memory-and-io.md) | Next: [Observability](observability.md)
