# examples/server_demo.chs - Long-Lived HTTP/1.1, SSE, WebSocket, & JobQueue Demo
#
# Run:
#   chant run examples/server_demo.chs

import "../lib/v2.chs"

task run_server_demo():
    cfg: TEXT = call server_config("127.0.0.1:8080", 4, 5000, 1000, 262144)
    req_raw: SLICE = "GET /events HTTP/1.1\r\nHost: localhost\r\nConnection: keep-alive\r\n\r\n"
    parsed: call parse_http1_request([req_raw], 8192, 64)
    if not parsed.is_ok():
        show "Invalid request"
        return
    sse_ev: TEXT = call format_sse_event("ping", "1", "{\"ok\":true}")
    ws_hdr: TEXT = call ws_handshake_response("dGhlIHNhbXBsZSBub25jZQ==")
    q: LIST<TEXT> = []
    q_res: call ring_enqueue([q], 4, "job:index_docs")
    q_ok: FLAG = q_res.is_ok()
    show "cfg=[cfg]"
    show "[sse_ev]"
    show "[ws_hdr]"
    show "job_queued=[q_ok]"

do run_server_demo
