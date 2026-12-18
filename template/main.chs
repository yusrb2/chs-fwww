# main.chs - Minimal Starter Entry Point for chs-fwww

import "./lib/fwww.chs"
import "./lib/metrics.chs"

# Dispatch incoming HTTP requests across starter routes.
# @return void
task dispatch_http():
    if call route_match("GET /"):
        call render_json(200, "{\"ok\":true,\"app\":\"chs-fwww\"}")
        return
    if call route_match("GET /health"):
        do health_handler
        return
    current_route: call route()
    call log_error("http_404", "Unmatched route: [current_route]")
    call render_json(404, "{\"ok\":false,\"error\":\"Not Found\"}")

if not (call connect_db()):
    call render_json(500, "{\"ok\":false,\"error\":\"Invalid database configuration\"}")
else:
    do dispatch_http
