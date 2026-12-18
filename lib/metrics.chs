# lib/metrics.chs - Healthcheck & Prometheus Observability Endpoints
#
# Exposes lightweight `GET /health` (JSON) and `GET /metrics` (Prometheus text).
# Reads live in-memory worker counters forwarded by `fwww_httpd` via
# `FWWW_METRIC_*` environment variables (zero disk I/O).

import "./fwww.chs"

# Read a numeric worker counter from an environment variable safely.
# @param  env_name  TEXT  Environment variable name (e.g. "FWWW_METRIC_REQUESTS_TOTAL").
# @return TEXT Non-negative integer string (defaults to "0").
task read_metric_counter(env_name: TEXT) -> TEXT:
    env [env_name] -> [raw] or:
        return "0"
    clean: trim [raw]
    if [clean] matches "^[0-9]+$":
        return [clean]
    return "0"

# Format live worker counters and DB state into Prometheus text exposition format.
# @pure
# @param  req_total      TEXT  Total HTTP requests handled.
# @param  err_total      TEXT  Total HTTP error responses.
# @param  not_mod_total  TEXT  Total 304 Not Modified responses.
# @param  bytes_sent     TEXT  Total response bytes sent.
# @param  active_conns   TEXT  Active keep-alive connections.
# @param  db_up          TEXT  "1" when DB ping succeeded, "0" otherwise.
# @return TEXT Prometheus v0.0.4 text payload.
task metrics_prometheus_body(req_total: TEXT, err_total: TEXT, not_mod_total: TEXT, bytes_sent: TEXT, active_conns: TEXT, db_up: TEXT) -> TEXT:
    mut out: "# HELP fwww_requests_total Total HTTP requests handled\n"
    out = "[out]# TYPE fwww_requests_total counter\n"
    out = "[out]fwww_requests_total [req_total]\n"
    out = "[out]# HELP fwww_errors_total Total HTTP error responses\n"
    out = "[out]# TYPE fwww_errors_total counter\n"
    out = "[out]fwww_errors_total [err_total]\n"
    out = "[out]# HELP fwww_responses_304_total Total 304 Not Modified responses\n"
    out = "[out]# TYPE fwww_responses_304_total counter\n"
    out = "[out]fwww_responses_304_total [not_mod_total]\n"
    out = "[out]# HELP fwww_bytes_sent_total Total HTTP response bytes sent\n"
    out = "[out]# TYPE fwww_bytes_sent_total counter\n"
    out = "[out]fwww_bytes_sent_total [bytes_sent]\n"
    out = "[out]# HELP fwww_active_connections Current active keep-alive connections\n"
    out = "[out]# TYPE fwww_active_connections gauge\n"
    out = "[out]fwww_active_connections [active_conns]\n"
    out = "[out]# HELP fwww_db_up Database connectivity status (1 = up, 0 = down)\n"
    out = "[out]# TYPE fwww_db_up gauge\n"
    out = "[out]fwww_db_up [db_up]"
    return [out]

# Handle `GET /health` by verifying database connectivity and returning JSON status.
# @return void
# @example
# call health_handler()
task health_handler():
    drv: call db_driver()
    ok: call db_ping()
    if [ok]:
        call render_json(200, "{\"status\":\"ok\",\"db\":\"up\",\"driver\":\"[drv]\"}")
        return
    call render_json(503, "{\"status\":\"degraded\",\"db\":\"down\",\"driver\":\"[drv]\"}")

# Handle `GET /metrics` by emitting Prometheus metrics from in-memory worker counters.
# @return void
# @example
# call metrics_handler()
task metrics_handler():
    req_total: call read_metric_counter("FWWW_METRIC_REQUESTS")
    err_total: call read_metric_counter("FWWW_METRIC_ERRORS")
    not_mod_total: call read_metric_counter("FWWW_METRIC_304")
    bytes_sent: call read_metric_counter("FWWW_METRIC_BYTES")
    active_conns: call read_metric_counter("FWWW_METRIC_ACTIVE")
    mut db_up: "0"
    if call db_ping():
        db_up = "1"
    body: call metrics_prometheus_body([req_total], [err_total], [not_mod_total], [bytes_sent], [active_conns], [db_up])
    sec: call security_headers_block()
    hdrs: "Status: 200 OK\nContent-Type: text/plain; version=0.0.4; charset=utf-8\nCache-Control: no-store, private\n[sec]"
    call flush_response(call build_cgi_response([hdrs], [body]))
